#!/data/data/com.termux/files/usr/bin/bash
#
# Менеджер резидентного демона llama-server (HTTP 127.0.0.1:8080 / Unix-сокет), OOM-защиты и single-flight flock.
# Соответствует Google Shell Style Guide.

LLM_RUNTIME_DIR="${LLM_RUNTIME_DIR:-${TMPDIR:-/data/data/com.termux/files/usr/tmp}/zerog-llm}"
if [[ -z "${LLM_USE_UDS+x}" ]]; then
  if [[ -n "${LLM_SOCK_PATH:-}" ]]; then
    LLM_USE_UDS=1
  else
    LLM_USE_UDS=0
  fi
fi
LLM_SOCK_PATH="${LLM_SOCK_PATH:-$LLM_RUNTIME_DIR/llama.sock}"
LLM_HTTP_URL="${LLM_HTTP_URL:-http://127.0.0.1:8080}"
LLM_CUSTOM_BUILD_DIR="${LLM_CUSTOM_BUILD_DIR:-$HOME/llama-src/build/bin}"
LLM_LOCK_FILE="${LLM_LOCK_FILE:-$LLM_RUNTIME_DIR/infer.lock}"
LLM_PRESET_STATE_FILE="${LLM_PRESET_STATE_FILE:-$LLM_RUNTIME_DIR/active_preset}"
LLM_MEMINFO_PATH="${LLM_MEMINFO_PATH:-/proc/meminfo}"
LLM_MIN_MEM_MB="${LLM_MIN_MEM_MB:-1250}"
LLM_SLEEP_IDLE_SEC="${LLM_SLEEP_IDLE_SEC:-300}"
LLM_MODELS_INI="${LLM_MODELS_INI:-$HOME/.config/zerog/models.ini}"
LLM_SLOT_SAVE_DIR="${LLM_SLOT_SAVE_DIR:-$HOME/.local/share/microagy/slots}"
LLM_DEFAULT_MODEL="${LLM_DEFAULT_MODEL:-$HOME/.local/share/microagy/gemma-3-1b-it-zerog-Q4_0.gguf}"
if [[ -z "${LLM_SERVER_BIN:-}" ]]; then
  if [[ -x "$LLM_CUSTOM_BUILD_DIR/llama-server" ]]; then
    LLM_SERVER_BIN="$LLM_CUSTOM_BUILD_DIR/llama-server"
  else
    LLM_SERVER_BIN="llama-server"
  fi
fi
LLM_DAEMON_JOB="${LLM_DAEMON_JOB:-llm-daemon}"
LLM_LOCK_TIMEOUT="${LLM_LOCK_TIMEOUT:-120}"

LLM_DAEMON_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

#######################################
# Выводит ошибку модуля llm_daemon в stderr.
# Arguments:
#   $* - Текст сообщения
#######################################
llm_daemon::err() {
  echo "ERROR: $*" >&2
}

#######################################
# Создаёт защищённый runtime-каталог (0700) для сокета и блокировок.
# Globals:
#   LLM_RUNTIME_DIR
#   LLM_SLOT_SAVE_DIR
#######################################
llm_ensure_runtime_dir() {
  local prev_umask
  prev_umask="$(umask)"
  umask 077
  mkdir -p "$LLM_RUNTIME_DIR" "$LLM_SLOT_SAVE_DIR"
  chmod 700 "$LLM_RUNTIME_DIR" "$LLM_SLOT_SAVE_DIR" 2>/dev/null || true
  umask "$prev_umask"
}

#######################################
# Возвращает доступный объём ОЗУ (МБ) из /proc/meminfo.
# Globals:
#   LLM_MEMINFO_PATH
# Outputs:
#   Целое число МБ на stdout
#######################################
llm_get_mem_available_mb() {
  local mem_avail_kb=0
  local mem_free_kb=0
  local buffers_kb=0
  local cached_kb=0
  local key val _rest

  if [[ -r "$LLM_MEMINFO_PATH" ]]; then
    while read -r key val _rest; do
      case "$key" in
        MemAvailable:*) mem_avail_kb="$val" ;;
        MemFree:*) mem_free_kb="$val" ;;
        Buffers:*) buffers_kb="$val" ;;
        Cached:*) cached_kb="$val" ;;
      esac
    done < "$LLM_MEMINFO_PATH"
  fi

  if (( mem_avail_kb <= 0 )); then
    mem_avail_kb=$((mem_free_kb + buffers_kb + cached_kb))
  fi
  echo $((mem_avail_kb / 1024))
}

#######################################
# Проверяет достаточность доступной ОЗУ перед запуском модели или обучением.
# Arguments:
#   $1 - Минимум МБ (по умолчанию LLM_MIN_MEM_MB)
# Returns:
#   0 если памяти достаточно, 1 при нехватке
#######################################
llm_check_mem_budget() {
  local required_mb="${1:-$LLM_MIN_MEM_MB}"
  local avail_mb
  avail_mb="$(llm_get_mem_available_mb)"
  if (( avail_mb < required_mb )); then
    llm_daemon::err "Недостаточно ОЗУ (MemAvailable=${avail_mb} МБ < ${required_mb} МБ). Выполните '0g system eco' или закройте фоновые приложения."
    return 1
  fi
  return 0
}

#######################################
# Выполняет команду под эксклюзивной блокировкой flock (защита от 2x RSS).
# Globals:
#   LLM_LOCK_FILE
#   LLM_LOCK_TIMEOUT
# Arguments:
#   $@ - Команда и аргументы
#######################################
llm_with_lock() {
  llm_ensure_runtime_dir
  if (( $# == 0 )); then
    llm_daemon::err "llm_with_lock требует команду."
    return 2
  fi
  local rc=0
  if command -v flock >/dev/null 2>&1; then
    (
      flock -w "$LLM_LOCK_TIMEOUT" 9 || {
        llm_daemon::err "Таймаут ожидания блокировки инференса ($LLM_LOCK_FILE)."
        exit 1
      }
      "$@"
    ) 9>"$LLM_LOCK_FILE" || rc=$?
    chmod 600 "$LLM_LOCK_FILE" 2>/dev/null || true
    return "$rc"
  else
    "$@"
  fi
}

#######################################
# Формирует аргументы запуска llama-server для POCO X4 Pro (Kryo Gold, q8_0 KV, HTTP/UDS).
# Arguments:
#   $1 - Путь к GGUF-модели
#   $2 - Общий размер контекста (-c, по умолчанию 4096)
#   $3 - Число слотов (-np, по умолчанию 1)
#   $4 - Лимит контекста на слот (--kv-unified-per-slot, по умолчанию 4096)
#   $5 - Автосон при простое в секундах (--sleep-idle-seconds, по умолчанию 300)
# Outputs:
#   По одному аргументу на строку
#######################################
llm_build_server_args() {
  local model_path="${1:-$LLM_DEFAULT_MODEL}"
  local ctx_size="${2:-4096}"
  local n_parallel="${3:-1}"
  local kv_per_slot="${4:-4096}"
  local sleep_sec="${5:-$LLM_SLEEP_IDLE_SEC}"

  local cpu_range="6-7"
  local threads=2
  if [[ -r "${LLM_DAEMON_LIB_DIR}/hw_accel.sh" ]]; then
    # shellcheck disable=SC1091
    . "${LLM_DAEMON_LIB_DIR}/hw_accel.sh"
    detect_hw_accelerators >/dev/null 2>&1 || true
    if [[ "${HW_GOLD_CORES:-}" == *","* ]]; then
      local first="${HW_GOLD_CORES%%,*}"
      local last="${HW_GOLD_CORES##*,}"
      if [[ "$first" =~ ^[0-9]+$ ]] && [[ "$last" =~ ^[0-9]+$ ]]; then
        cpu_range="${first}-${last}"
      fi
      threads="$(printf '%s' "$HW_GOLD_CORES" | awk -F',' '{print NF}')"
      (( threads > 0 )) || threads=2
    fi
  fi

  local bind_args=()
  if (( LLM_USE_UDS == 1 )); then
    bind_args=("--host" "$LLM_SOCK_PATH")
  else
    local host_port="${LLM_HTTP_URL#http://}"
    host_port="${host_port#https://}"
    host_port="${host_port%%/*}"
    local bind_host="${host_port%%:*}"
    local bind_port="${host_port##*:}"
    [[ -z "$bind_host" ]] && bind_host="127.0.0.1"
    [[ "$bind_port" =~ ^[0-9]+$ ]] || bind_port="8080"
    bind_args=("--host" "$bind_host" "--port" "$bind_port" "--jinja")
  fi

  printf '%s\n' \
    "-m" "$model_path" \
    "${bind_args[@]}" \
    "-Cr" "$cpu_range" \
    "--cpu-strict" "1" \
    "-t" "$threads" \
    "-Crb" "$cpu_range" \
    "--cpu-strict-batch" "1" \
    "-tb" "$threads" \
    "-c" "$ctx_size" \
    "-np" "$n_parallel" \
    "-kvu" \
    "--kv-unified-per-slot" "$kv_per_slot" \
    "--swa-full" \
    "-ctk" "q8_0" \
    "-ctv" "q8_0" \
    "-fa" "auto" \
    "--cache-prompt" \
    "--cache-reuse" "64" \
    "-sps" "0.50" \
    "--slot-save-path" "$LLM_SLOT_SAVE_DIR" \
    "--sleep-idle-seconds" "$sleep_sec" \
    "--no-warmup"
}

#######################################
# Проверяет доступность резидентного llama-server (/health).
#######################################
llm_daemon_is_healthy() {
  if (( LLM_USE_UDS == 1 )); then
    [[ -S "$LLM_SOCK_PATH" ]] || return 1
    curl -sf --unix-socket "$LLM_SOCK_PATH" -m 1 http://localhost/health >/dev/null 2>&1
  else
    local h_out
    h_out="$(curl -sf -m 1 "${LLM_HTTP_URL}/health" 2>/dev/null || true)"
    printf '%s' "$h_out" | grep -q '"ok"'
  fi
}

#######################################
# Запускает резидентный демон llama-server через supervisor.sh (single model).
#######################################
llm_daemon_start() {
  local preset="${1:-fast-1b}"
  local model_path="${2:-$LLM_DEFAULT_MODEL}"
  local ctx_size="${3:-4096}"
  local n_parallel="${4:-1}"
  local kv_per_slot="${5:-4096}"
  local sleep_sec="${6:-$LLM_SLEEP_IDLE_SEC}"

  llm_ensure_runtime_dir
  if [[ ! -r "${LLM_DAEMON_LIB_DIR}/supervisor.sh" ]]; then
    llm_daemon::err "Не найден supervisor.sh в $LLM_DAEMON_LIB_DIR"
    return 1
  fi
  # shellcheck disable=SC1091
  . "${LLM_DAEMON_LIB_DIR}/supervisor.sh"

  local current_preset=""
  [[ -f "$LLM_PRESET_STATE_FILE" ]] && current_preset="$(cat "$LLM_PRESET_STATE_FILE" 2>/dev/null || true)"

  if llm_daemon_is_healthy; then
    if [[ "$current_preset" == "$preset" ]] || [[ -z "$current_preset" ]]; then
      printf '%s\n' "$preset" > "$LLM_PRESET_STATE_FILE"
      local ep_label="$LLM_HTTP_URL"
      (( LLM_USE_UDS == 1 )) && ep_label="$LLM_SOCK_PATH"
      echo "✓ Демон llama-server (preset=$preset) уже работает: $ep_label"
      return 0
    fi
    llm_daemon_stop >/dev/null 2>&1 || true
  fi

  if [[ ! -s "$model_path" ]]; then
    llm_daemon::err "Файл модели не найден или пуст: $model_path"
    return 1
  fi

  llm_check_mem_budget "$LLM_MIN_MEM_MB" || return 1

  if ! command -v "$LLM_SERVER_BIN" >/dev/null 2>&1 && [[ ! -x "$LLM_SERVER_BIN" ]]; then
    llm_daemon::err "Бинарник сервера не найден: $LLM_SERVER_BIN"
    return 1
  fi

  rm -f "${LLM_RUNTIME_DIR}/slot0_key" "${LLM_RUNTIME_DIR}/slot1_key"
  (( LLM_USE_UDS == 1 )) && rm -f "$LLM_SOCK_PATH"

  local args=()
  local line
  while IFS= read -r line; do
    args+=("$line")
  done < <(llm_build_server_args "$model_path" "$ctx_size" "$n_parallel" "$kv_per_slot" "$sleep_sec")

  local cmd=""
  if [[ "$LLM_SERVER_BIN" == "$LLM_CUSTOM_BUILD_DIR/"* ]]; then
    cmd+="export LD_LIBRARY_PATH=$(printf '%q' "$LLM_CUSTOM_BUILD_DIR"); export OMP_WAIT_POLICY=PASSIVE; "
  fi
  cmd+="exec $(printf '%q' "$LLM_SERVER_BIN")"
  local a
  for a in "${args[@]}"; do
    cmd+=" $(printf '%q' "$a")"
  done

  supervisor_run "$LLM_DAEMON_JOB" "$cmd" >/dev/null
  printf '%s\n' "$preset" > "$LLM_PRESET_STATE_FILE"
  chmod 600 "$LLM_PRESET_STATE_FILE" 2>/dev/null || true

  local _retry
  for _retry in $(seq 1 80); do
    if llm_daemon_is_healthy; then
      local ep_label="$LLM_HTTP_URL"
      (( LLM_USE_UDS == 1 )) && ep_label="$LLM_SOCK_PATH"
      echo "✓ Резидентный демон llama-server запущен (RUNNING, preset=$preset, socket=$ep_label)"
      return 0
    fi
    sleep 0.25
  done

  llm_daemon::err "Таймаут запуска llama-server. Проверьте: 0g task logs $LLM_DAEMON_JOB"
  return 1
}

#######################################
# Останавливает резидентный демон llama-server и очищает состояние слотов.
#######################################
llm_daemon_stop() {
  if [[ -r "${LLM_DAEMON_LIB_DIR}/supervisor.sh" ]]; then
    # shellcheck disable=SC1091
    . "${LLM_DAEMON_LIB_DIR}/supervisor.sh"
    supervisor_stop "$LLM_DAEMON_JOB" >/dev/null 2>&1 || true
  fi
  rm -f "$LLM_SOCK_PATH" "${LLM_RUNTIME_DIR}/slot0_key" "${LLM_RUNTIME_DIR}/slot1_key" "$LLM_PRESET_STATE_FILE"
  echo "✓ Резидентный демон llama-server остановлен (STOPPED)."
}

#######################################
# Возвращает JSON-снимок KV-слотов из /slots.
#######################################
llm_daemon_slots() {
  if ! llm_daemon_is_healthy; then
    echo "[]"
    return 1
  fi
  if (( LLM_USE_UDS == 1 )); then
    curl -sf --unix-socket "$LLM_SOCK_PATH" -m 2 http://localhost/slots
  else
    curl -sf -m 2 "${LLM_HTTP_URL}/slots"
  fi
}

#######################################
# Выводит статус резидентного демона llama-server (--json или текст).
#######################################
llm_daemon_status() {
  local fmt="${1:-text}"
  local status="STOPPED"
  local pid=""
  local preset="none"
  local avail_mb
  avail_mb="$(llm_get_mem_available_mb)"

  if [[ -r "${LLM_DAEMON_LIB_DIR}/supervisor.sh" ]]; then
    # shellcheck disable=SC1091
    . "${LLM_DAEMON_LIB_DIR}/supervisor.sh"
    pid="$(supervisor_get_pid "$LLM_DAEMON_JOB" 2>/dev/null || true)"
  fi
  if llm_daemon_is_healthy; then
    status="RUNNING"
  fi
  if [[ -f "$LLM_PRESET_STATE_FILE" ]]; then
    preset="$(cat "$LLM_PRESET_STATE_FILE" 2>/dev/null || echo "fast-1b")"
  elif [[ "$status" == "RUNNING" ]]; then
    preset="fast-1b"
  fi

  local ep_val="$LLM_HTTP_URL"
  (( LLM_USE_UDS == 1 )) && ep_val="$LLM_SOCK_PATH"

  if [[ "$fmt" == "--json" ]] || [[ "$fmt" == "json" ]]; then
    local slots_json="[]"
    if [[ "$status" == "RUNNING" ]]; then
      slots_json="$(llm_daemon_slots 2>/dev/null || echo "[]")"
    fi
    qjs -e '
      const [status, preset, sock, pidRaw, availMb, slotsRaw] = scriptArgs;
      let slots = [];
      try { slots = JSON.parse(slotsRaw); } catch {}
      const pid = /^\d+$/.test(pidRaw) ? parseInt(pidRaw, 10) : null;
      console.log(JSON.stringify({
        status,
        preset,
        socket: sock,
        pid,
        mem_available_mb: parseInt(availMb, 10) || 0,
        slots
      }));
    ' "$status" "$preset" "$ep_val" "${pid:-}" "$avail_mb" "$slots_json"
  else
    echo "=== [ZeroG Local LLM Daemon (llama-server v2)] ==="
    echo "• Status:        $status"
    echo "• Preset:        $preset"
    echo "• Endpoint:      $ep_val"
    echo "• PID:           ${pid:-none}"
    echo "• MemAvailable:  ${avail_mb} MB (min budget: ${LLM_MIN_MEM_MB} MB)"
  fi
}
