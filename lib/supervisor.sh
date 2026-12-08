#!/data/data/com.termux/files/usr/bin/bash
#
# Супервизор фоновых задач (task) и управления логами (supervisor).
# Соответствует Google Shell Style Guide.

TASKMGR_STATE_DIR="${TASKMGR_STATE_DIR:-$HOME/taskmgr/state}"
TASKMGR_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JOBS_DB_JS="$TASKMGR_LIB_DIR/jobs_db.js"
# shellcheck source=/data/data/com.termux/files/home/taskmgr/lib/procinfo.sh
[[ -r "$TASKMGR_LIB_DIR/procinfo.sh" ]] && ! declare -f is_protected_pid >/dev/null 2>&1 && . "$TASKMGR_LIB_DIR/procinfo.sh"

#######################################
# Читает время старта процесса (поле 22 /proc/<pid>/stat) для защиты от повторного использования PID.
# Arguments:
#   $1 - PID процесса
#######################################
supervisor_get_pid_start_ticks() {
  local pid="${1:-}"
  [[ -n "$pid" ]] && [[ "$pid" =~ ^[0-9]+$ ]] && [[ -r "/proc/$pid/stat" ]] || return 0
  awk '{
    p = match($0, /\)[^)]*$/)
    if (p > 0) {
      split(substr($0, p + 2), a, " ")
      print a[20]
    }
  }' "/proc/$pid/stat" 2>/dev/null || true
}

#######################################
# Выводит сообщение об ошибке в stderr.
# Arguments:
#   $* - Текст ошибки
#######################################
supervisor::err() {
  echo "ERROR: $*" >&2
}

#######################################
# Инициализирует директорию состояния и реестр задач jobs.json.
# Globals:
#   TASKMGR_STATE_DIR
# Arguments:
#   $1 - Директория состояния (необязательно)
#######################################
init_supervisor() {
  local state_dir="${1:-$TASKMGR_STATE_DIR}"
  TASKMGR_STATE_DIR="$state_dir"
  umask 077
  mkdir -p "$TASKMGR_STATE_DIR/logs"
  chmod 700 "$TASKMGR_STATE_DIR" "$TASKMGR_STATE_DIR/logs" 2>/dev/null || true
  if [[ ! -f "$TASKMGR_STATE_DIR/jobs.json" ]]; then
    echo "[]" > "$TASKMGR_STATE_DIR/jobs.json"
  fi
  chmod 600 "$TASKMGR_STATE_DIR/jobs.json" 2>/dev/null || true
}

#######################################
# Проверяет корректность имени задачи (защита от обхода путей).
# Arguments:
#   $1 - Имя задачи (TASK_NAME)
# Returns:
#   0 если имя допустимо, 1 при ошибке
#######################################
validate_job_name() {
  local name="${1:-}"
  if [[ -z "$name" ]]; then
    supervisor::err "Task name is required."
    return 1
  fi
  case "$name" in
    *..*|*/*|*[!a-zA-Z0-9_.-]*)
      supervisor::err "Invalid task name '$name'. Only [a-zA-Z0-9_.-] without '..' allowed."
      return 1
      ;;
  esac
  return 0
}

#######################################
# Запускает фоновую задачу под управлением супервизора.
# Globals:
#   TASKMGR_STATE_DIR
#   JOBS_DB_JS
# Arguments:
#   $1 - Имя задачи (TASK_NAME)
#   $2 - Команда для выполнения (COMMAND)
# Outputs:
#   Имя запущенной задачи на stdout
#######################################
supervisor_run() {
  local name="${1:-}"
  local cmd="${2:-}"
  init_supervisor "$TASKMGR_STATE_DIR"

  if [[ -z "$name" ]] || [[ -z "$cmd" ]]; then
    supervisor::err "Task name and command are required."
    return 1
  fi
  validate_job_name "$name" || return 1

  local existing_pid
  existing_pid="$(supervisor_get_pid "$name" 2>/dev/null || true)"
  if [[ -n "$existing_pid" ]] && [[ "$existing_pid" =~ ^[0-9]+$ ]] && (( existing_pid > 0 )) && kill -0 "$existing_pid" 2>/dev/null; then
    supervisor_stop "$name" >/dev/null 2>&1 || true
  fi

  local log_file="$TASKMGR_STATE_DIR/logs/$name.log"
  local pid_file="$TASKMGR_STATE_DIR/logs/$name.pid"

  : > "$pid_file"
  (
    set +m 2>/dev/null || true
    export PATH="/data/data/com.termux/files/home/.local/bin:/data/data/com.termux/files/usr/bin:${PATH}"
    setsid nohup bash -c 'eval "$1"' _ "$cmd" </dev/null >"$log_file" 2>&1 &
    echo $! > "$pid_file"
  )
  local bg_pid
  bg_pid="$(cat "$pid_file" 2>/dev/null || echo "")"

  local started_at start_ticks=""
  started_at="$(date -Iseconds 2>/dev/null || date +"%Y-%m-%dT%H:%M:%S")"
  start_ticks="$(supervisor_get_pid_start_ticks "$bg_pid")"

  qjs -m "$JOBS_DB_JS" add "$TASKMGR_STATE_DIR" "$name" "$bg_pid" "$cmd" "$started_at" "$start_ticks"
  echo "$name"
}

#######################################
# Возвращает статус задачи (RUNNING, STOPPED и т.д.).
# Arguments:
#   $1 - Имя задачи
#######################################
supervisor_get_status() {
  local job_id="${1:-}"
  validate_job_name "$job_id" || return 1
  init_supervisor "$TASKMGR_STATE_DIR"
  qjs -m "$JOBS_DB_JS" status "$TASKMGR_STATE_DIR" "$job_id"
}

#######################################
# Возвращает PID фоновой задачи.
# Arguments:
#   $1 - Имя задачи
#######################################
supervisor_get_pid() {
  local job_id="${1:-}"
  validate_job_name "$job_id" || return 1
  init_supervisor "$TASKMGR_STATE_DIR"
  qjs -m "$JOBS_DB_JS" pid "$TASKMGR_STATE_DIR" "$job_id"
}

#######################################
# Выводит журнал (лог) задачи.
# Arguments:
#   $1 - Имя задачи
#######################################
supervisor_get_logs() {
  local job_id="${1:-}"
  validate_job_name "$job_id" || return 1
  init_supervisor "$TASKMGR_STATE_DIR"
  local log_file="$TASKMGR_STATE_DIR/logs/$job_id.log"
  if [[ -f "$log_file" ]]; then
    cat "$log_file"
  else
    echo "(No logs recorded for $job_id)"
  fi
}

#######################################
# Выводит таблицу всех фоновых задач.
#######################################
supervisor_list_jobs() {
  init_supervisor "$TASKMGR_STATE_DIR"
  printf "%-18s %-8s %-10s %-20s %s\n" "JOB_NAME" "PID" "STATUS" "STARTED" "COMMAND"
  printf "%-18s %-8s %-10s %-20s %s\n" "------------------" "------" "----------" "--------------------" "-------"
  qjs -m "$JOBS_DB_JS" list "$TASKMGR_STATE_DIR"
}

#######################################
# Останавливает выполняющуюся задачу и её дочерние процессы.
# Arguments:
#   $1 - Имя задачи
#######################################
supervisor_stop() {
  local job_id="${1:-}"
  validate_job_name "$job_id" || return 1
  init_supervisor "$TASKMGR_STATE_DIR"

  local pid
  pid="$(supervisor_get_pid "$job_id")"
  if [[ -n "$pid" ]] && [[ "$pid" =~ ^[0-9]+$ ]] && (( pid > 0 )); then
    local skip_kill=0
    if declare -f is_protected_pid >/dev/null 2>&1 && is_protected_pid "$pid"; then
      supervisor::err "Refusing to terminate protected PID $pid for task '$job_id'."
      skip_kill=1
    else
      local rec_ticks cur_ticks
      rec_ticks="$(qjs -m "$JOBS_DB_JS" get_start_ticks "$TASKMGR_STATE_DIR" "$job_id" 2>/dev/null || true)"
      cur_ticks="$(supervisor_get_pid_start_ticks "$pid")"
      if [[ -n "$rec_ticks" ]] && [[ -n "$cur_ticks" ]] && [[ "$rec_ticks" != "$cur_ticks" ]]; then
        supervisor::err "PID $pid was reused (start_ticks mismatch for '$job_id'); skipping kill."
        skip_kill=1
      fi
    fi
    if (( skip_kill == 0 )); then
      pkill -TERM -P "$pid" 2>/dev/null || true
      kill -TERM -- "-$pid" 2>/dev/null || true
      kill -TERM "$pid" 2>/dev/null || true
      sleep 0.2
      pkill -KILL -P "$pid" 2>/dev/null || true
      kill -KILL -- "-$pid" 2>/dev/null || true
      if kill -0 "$pid" 2>/dev/null; then
        kill -KILL "$pid" 2>/dev/null || true
      fi
    fi
  fi

  qjs -m "$JOBS_DB_JS" stop "$TASKMGR_STATE_DIR" "$job_id"
}

#######################################
# Перезапускает фоновую задачу.
# Arguments:
#   $1 - Имя задачи
#######################################
supervisor_restart() {
  local job_id="${1:-}"
  validate_job_name "$job_id" || return 1
  init_supervisor "$TASKMGR_STATE_DIR"

  local cmd
  cmd="$(qjs -m "$JOBS_DB_JS" get_cmd "$TASKMGR_STATE_DIR" "$job_id")"

  if [[ -z "$cmd" ]]; then
    supervisor::err "Cannot restart unknown task $job_id"
    return 1
  fi

  supervisor_stop "$job_id"
  supervisor_run "$job_id" "$cmd"
}

#######################################
# Останавливает и удаляет задачу из реестра.
# Arguments:
#   $1 - Имя задачи
#######################################
supervisor_delete() {
  local job_id="${1:-}"
  validate_job_name "$job_id" || return 1
  init_supervisor "$TASKMGR_STATE_DIR"
  supervisor_stop "$job_id"
  qjs -m "$JOBS_DB_JS" delete "$TASKMGR_STATE_DIR" "$job_id"
}

#######################################
# Возвращает список всех задач в формате JSON.
#######################################
supervisor_get_json() {
  init_supervisor "$TASKMGR_STATE_DIR"
  qjs -m "$JOBS_DB_JS" json "$TASKMGR_STATE_DIR"
}
