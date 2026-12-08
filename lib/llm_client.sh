#!/data/data/com.termux/files/usr/bin/bash
#
# HTTP (127.0.0.1:8080) / Unix-Socket клиент к резидентному llama-server (KV-slots + chat history + ReAct grammar).
# Соответствует Google Shell Style Guide.

LLM_CLIENT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LLM_ROUTER_JS="${LLM_ROUTER_JS:-$LLM_CLIENT_LIB_DIR/llm_router.js}"
LLM_CURL_TIMEOUT="${LLM_CURL_TIMEOUT:-240}"

if [[ -r "$LLM_CLIENT_LIB_DIR/llm_daemon.sh" ]] && ! declare -f llm_daemon_is_healthy >/dev/null 2>&1; then
  # shellcheck disable=SC1091
  . "$LLM_CLIENT_LIB_DIR/llm_daemon.sh"
fi

#######################################
# Разрешает параметры пресета через llm_router.js.
# Arguments:
#   $1 - Имя пресета (по умолчанию: fast-1b)
# Outputs:
#   Строка model|ctx|np|kv_per_slot|sleep_idle|min_mem
#######################################
llm_resolve_preset() {
  local preset="${1:-fast-1b}"
  local raw
  raw="$(qjs -m "$LLM_ROUTER_JS" resolve "$preset" 2>/dev/null)" || return 1
  qjs -e '
    const p = JSON.parse(scriptArgs[0]);
    if (!p.valid) throw 1;
    console.log([p.model, p.ctx_size, p.np, p.kv_per_slot, p.sleep_idle, p.min_mem_mb].join("|"));
  ' "$raw"
}

#######################################
# Гарантирует готовность резидентного демона (если режим LLM_DAEMON не 0).
# Arguments:
#   $1 - Имя пресета (по умолчанию: fast-1b)
# Returns:
#   0 если сервер готов к запросам, 1 если нужен холодный fallback
#######################################
llm_ensure_client_ready() {
  local preset="${1:-fast-1b}"
  local mode="${LLM_DAEMON:-auto}"
  if [[ "$mode" == "0" ]] || [[ "$mode" == "off" ]] || [[ "$mode" == "false" ]]; then
    return 1
  fi

  local resolved
  resolved="$(llm_resolve_preset "$preset" 2>/dev/null)" || return 1
  local model ctx np kv_slot sleep_s
  IFS='|' read -r model ctx np kv_slot sleep_s _min_mem <<< "$resolved"

  local cur_preset=""
  [[ -f "$LLM_PRESET_STATE_FILE" ]] && cur_preset="$(cat "$LLM_PRESET_STATE_FILE" 2>/dev/null || true)"

  if llm_daemon_is_healthy; then
    if [[ -z "$cur_preset" ]] || [[ "$cur_preset" == "$preset" ]]; then
      return 0
    fi
  fi

  if [[ -s "$model" ]] && { command -v "$LLM_SERVER_BIN" >/dev/null 2>&1 || [[ -x "$LLM_SERVER_BIN" ]]; }; then
    llm_daemon_start "$preset" "$model" "$ctx" "$np" "$kv_slot" "$sleep_s" >/dev/null 2>&1 && return 0
  fi

  return 1
}

#######################################
# Отправляет /completion запрос в резидентный llama-server (HTTP 127.0.0.1:8080 или UDS).
#######################################
llm_infer_completion() {
  local slot_id="${1:-0}"
  local prompt="${2:-}"
  local max_tok="${3:-160}"
  local grammar_file="${4:-}"
  local stop_json="${5:-}"
  local meta_out_file="${6:-}"

  local effective_slot="$slot_id"
  if (( ${LLM_USE_UDS:-0} == 0 )); then
    effective_slot="0"
    if [[ "$slot_id" != "0" ]]; then
      rm -f "${LLM_RUNTIME_DIR:-}/slot0_key" 2>/dev/null || true
    fi
  fi

  local req_json
  req_json="$(qjs --std -e '
    const [slotStr, prompt, maxTokStr, gFile, stopRaw] = scriptArgs;
    const slotNum = parseInt(slotStr, 10);
    const payload = {
      prompt,
      n_predict: parseInt(maxTokStr, 10) || 160,
      temperature: 0,
      repeat_penalty: 1.1,
      id_slot: Number.isNaN(slotNum) ? 0 : slotNum,
      cache_prompt: true
    };
    if (gFile) {
      const gContent = std.loadFile(gFile);
      if (gContent) payload.grammar = gContent;
    }
    if (stopRaw) {
      try {
        const parsed = JSON.parse(stopRaw);
        if (Array.isArray(parsed)) payload.stop = parsed;
      } catch {}
    }
    console.log(JSON.stringify(payload));
  ' "$effective_slot" "$prompt" "$max_tok" "$grammar_file" "$stop_json")"

  local req_file
  req_file="${LLM_RUNTIME_DIR}/req_$$.json"
  llm_ensure_runtime_dir
  printf '%s' "$req_json" > "$req_file"

  local resp=""
  local rc=0
  if (( ${LLM_USE_UDS:-0} == 1 )); then
    resp="$(curl -sf --unix-socket "$LLM_SOCK_PATH" -m "$LLM_CURL_TIMEOUT" -H 'Content-Type: application/json' \
      --data-binary "@${req_file}" http://localhost/completion 2>/dev/null)" || rc=$?
  else
    resp="$(curl -sf -m "$LLM_CURL_TIMEOUT" -H 'Content-Type: application/json' \
      --data-binary "@${req_file}" "${LLM_HTTP_URL}/completion" 2>/dev/null)" || rc=$?
  fi
  rm -f "$req_file"

  if (( rc != 0 )) || [[ -z "$resp" ]]; then
    return 1
  fi

  printf '%s' "$resp" > "${LLM_RUNTIME_DIR}/last_completion.json" 2>/dev/null || true
  if [[ -n "$meta_out_file" ]]; then
    printf '%s' "$resp" > "$meta_out_file"
  fi

  qjs --std -e '
    const r = JSON.parse(scriptArgs[0]);
    if (r.error) throw new Error(r.error.message || "completion error");
    std.out.puts(String(r.content ?? ""));
  ' "$resp"
}

#######################################
# Сохраняет KV-состояние слота llama-server на диск (--slot-save-path).
#######################################
llm_slot_save() {
  local slot_id="${1:-0}"
  local filename="${2:-slot-${slot_id}.bin}"
  if (( ${LLM_USE_UDS:-0} == 1 )); then
    [[ -S "$LLM_SOCK_PATH" ]] || return 1
    curl -sf --unix-socket "$LLM_SOCK_PATH" -m 10 -X POST -H 'Content-Type: application/json' \
      -d "{\"filename\":\"${filename}\"}" \
      "http://localhost/slots/${slot_id}?action=save" >/dev/null 2>&1
  else
    curl -sf -m 10 -X POST -H 'Content-Type: application/json' \
      -d "{\"filename\":\"${filename}\"}" \
      "${LLM_HTTP_URL}/slots/${slot_id}?action=save" >/dev/null 2>&1
  fi
}

#######################################
# Восстанавливает KV-состояние слота llama-server с диска (--slot-save-path).
#######################################
llm_slot_restore() {
  local slot_id="${1:-0}"
  local filename="${2:-slot-${slot_id}.bin}"
  if (( ${LLM_USE_UDS:-0} == 1 )); then
    [[ -S "$LLM_SOCK_PATH" ]] || return 1
    curl -sf --unix-socket "$LLM_SOCK_PATH" -m 10 -X POST -H 'Content-Type: application/json' \
      -d "{\"filename\":\"${filename}\"}" \
      "http://localhost/slots/${slot_id}?action=restore" >/dev/null 2>&1
  else
    curl -sf -m 10 -X POST -H 'Content-Type: application/json' \
      -d "{\"filename\":\"${filename}\"}" \
      "${LLM_HTTP_URL}/slots/${slot_id}?action=restore" >/dev/null 2>&1
  fi
}

#######################################
# Подготавливает слот 0 для раздела БЗ: проверяет RAM-ключ или восстанавливает .bin.
#######################################
llm_slot_prepare_kb() {
  local shard="${1:-termux}"
  local shard_md="${2:-}"
  local key_file="${LLM_RUNTIME_DIR}/slot0_key"
  local slot_file="${LLM_SLOT_SAVE_DIR}/kb-${shard}.bin"
  local cur_key=""
  [[ -f "$key_file" ]] && cur_key="$(cat "$key_file" 2>/dev/null || true)"

  if [[ "$cur_key" == "$shard" ]]; then
    echo "HOT"
    return 0
  fi
  if [[ -s "$slot_file" ]] \
    && { [[ -z "$shard_md" ]] || [[ "$slot_file" -nt "$shard_md" ]]; } \
    && { [[ ! -s "${LLM_DEFAULT_MODEL:-}" ]] || [[ ! "${LLM_DEFAULT_MODEL}" -nt "$slot_file" ]]; }; then
    if llm_slot_restore 0 "kb-${shard}.bin"; then
      printf '%s\n' "$shard" > "$key_file"
      echo "RESTORED"
      return 0
    fi
  fi
  echo "COLD"
}

#######################################
# Отправляет историю сообщений на /v1/chat/completions.
#######################################
llm_chat_completion() {
  local slot_id="${1:-1}"
  local messages_json="${2:-[]}"
  local max_tok="${3:-160}"

  local effective_slot="$slot_id"
  if (( ${LLM_USE_UDS:-0} == 0 )); then
    effective_slot="0"
    if [[ "$slot_id" != "0" ]]; then
      rm -f "${LLM_RUNTIME_DIR:-}/slot0_key" 2>/dev/null || true
    fi
  fi

  local req_json
  req_json="$(qjs --std -e '
    const [slotStr, msgsRaw, maxTokStr] = scriptArgs;
    const messages = JSON.parse(msgsRaw);
    const slotNum = parseInt(slotStr, 10);
    const payload = {
      model: "fast-1b",
      messages,
      max_tokens: parseInt(maxTokStr, 10) || 160,
      temperature: 0,
      repeat_penalty: 1.1,
      id_slot: Number.isNaN(slotNum) ? 1 : slotNum,
      cache_prompt: true
    };
    console.log(JSON.stringify(payload));
  ' "$effective_slot" "$messages_json" "$max_tok")"

  local req_file="${LLM_RUNTIME_DIR}/chat_req_$$.json"
  llm_ensure_runtime_dir
  printf '%s' "$req_json" > "$req_file"

  local resp=""
  local rc=0
  if (( ${LLM_USE_UDS:-0} == 1 )); then
    resp="$(curl -sf --unix-socket "$LLM_SOCK_PATH" -m 120 -H 'Content-Type: application/json' \
      --data-binary "@${req_file}" http://localhost/v1/chat/completions 2>/dev/null)" || rc=$?
  else
    resp="$(curl -sf -m 120 -H 'Content-Type: application/json' \
      --data-binary "@${req_file}" "${LLM_HTTP_URL}/v1/chat/completions" 2>/dev/null)" || rc=$?
  fi
  rm -f "$req_file"

  if (( rc != 0 )) || [[ -z "$resp" ]]; then
    return 1
  fi

  qjs --std -e '
    const r = JSON.parse(scriptArgs[0]);
    const text = r?.choices?.[0]?.message?.content ?? r?.content ?? "";
    std.out.puts(String(text));
  ' "$resp"
}
