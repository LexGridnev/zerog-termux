#!/data/data/com.termux/files/usr/bin/bash
#
# Гибридный маршрутизатор быстрых решений: Local-First (Gemma-3-1B) + эскалация в agy --print.
# Соответствует Google Shell Style Guide.

LLM_HYBRID_TASKMGR_DIR="${TASKMGR_DIR:-$HOME/taskmgr}"
LLM_HYBRID_ROUTER_JS="${LLM_HYBRID_TASKMGR_DIR}/lib/llm_router.js"
LLM_CLOUD_BIN="${LLM_CLOUD_BIN:-$HOME/.local/bin/agy}"
LLM_CLOUD_MODEL="${LLM_CLOUD_MODEL:-gemini-3.8-flash-low}"
LLM_CLOUD_EFFORT="${LLM_CLOUD_EFFORT:-low}"
LLM_CLOUD_TIMEOUT="${LLM_CLOUD_TIMEOUT:-25s}"
LLM_RUNTIME_DIR="${LLM_RUNTIME_DIR:-${TMPDIR:-/data/data/com.termux/files/usr/tmp}/zerog-llm}"
LLM_HYBRID_STATS_FILE="${LLM_HYBRID_STATS_FILE:-${LLM_RUNTIME_DIR}/hybrid_stats.json}"
LLM_GEMINI_KEY_FILE="${LLM_GEMINI_KEY_FILE:-${ZEROG_CONFIG_DIR:-$HOME/.config/zerog}/gemini_api_key}"
LLM_DECISIONS_URL="${LLM_DECISIONS_URL:-https://generativelanguage.googleapis.com/v1beta/decisions}"
LLM_DECISIONS_MODEL="${LLM_DECISIONS_MODEL:-gemini-decision-1}"
LLM_DECISIONS_TIMEOUT="${LLM_DECISIONS_TIMEOUT:-6}"

readonly LLM_HYBRID_SCHEMA='{"type":"object","required":["route","confidence","action","reason","answer"],"additionalProperties":false,"properties":{"route":{"type":"string","enum":["local","cloud","hybrid"]},"confidence":{"type":"number"},"action":{"type":"string","enum":["answer","run_local_agent","run_local_ask","escalate_full"]},"reason":{"type":"string"},"answer":{"type":"string"}}}'

#######################################
# Возвращает текущее время в миллисекундах.
#######################################
llm_hybrid_now_ms() {
  local raw=""
  raw="$(date +%s%3N 2>/dev/null || true)"
  if [[ "$raw" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$raw"
  else
    printf '%s\n' $(( $(date +%s) * 1000 ))
  fi
}

#######################################
# Создаёт защищённую рабочую директорию для agy --print (0700).
# Outputs:
#   Путь к рабочей директории на stdout
#######################################
llm_hybrid_ensure_ws() {
  local ws_dir="${LLM_RUNTIME_DIR}/agy_decide_ws"
  local prev_umask
  prev_umask="$(umask)"
  umask 077
  mkdir -p "$LLM_RUNTIME_DIR" "$ws_dir"
  chmod 700 "$LLM_RUNTIME_DIR" "$ws_dir" 2>/dev/null || true
  umask "$prev_umask"
  printf '%s\n' "$ws_dir"
}

#######################################
# Проверяет, доступен ли облачный вызов через agy --print (и исключает рекурсию agy-smart).
#######################################
llm_cloud_is_available() {
  [[ "${SIMULATE_OFFLINE:-0}" == "1" ]] && return 1
  [[ "${NO_CLOUD:-0}" == "1" ]] && return 1
  [[ -x "$LLM_CLOUD_BIN" ]] || return 1
  [[ "$(basename "$LLM_CLOUD_BIN")" != "agy-smart" ]] || return 1
  return 0
}

#######################################
# Атомарно обновляет счётчики решений Local-First / Cloud Escalation.
# Arguments:
#   $1 - Источник: local | cloud | local_offline
#   $2 - Латентность (мс)
#######################################
llm_hybrid_record_stat() {
  local source="${1:-local}"
  local latency_ms="${2:-0}"
  local stats_file="${LLM_HYBRID_STATS_FILE}"
  local dir tmp_file prev_umask
  dir="$(dirname "$stats_file")"
  prev_umask="$(umask)"
  umask 077
  mkdir -p "$dir"
  chmod 700 "$dir" 2>/dev/null || true
  tmp_file="${dir}/.hybrid_stats_tmp_$$.json"
  qjs --std -e '
    const [statsPath, src, latStr] = scriptArgs;
    let st = { local_decisions: 0, cloud_escalations: 0, offline_fallbacks: 0, last_source: "none", last_latency_ms: 0 };
    try {
      const raw = std.loadFile(statsPath);
      if (raw) st = { ...st, ...JSON.parse(raw) };
    } catch {}
    if (src === "cloud") st.cloud_escalations += 1;
    else if (src === "local_offline") {
      st.local_decisions += 1;
      st.offline_fallbacks += 1;
    } else {
      st.local_decisions += 1;
    }
    st.last_source = src;
    st.last_latency_ms = parseInt(latStr, 10) || 0;
    const f = std.open(statsPath + ".tmp", "w");
    f.puts(JSON.stringify(st));
    f.close();
  ' "$stats_file" "$source" "$latency_ms" 2>/dev/null || true
  if [[ -f "${stats_file}.tmp" ]]; then
    mv -f "${stats_file}.tmp" "$stats_file"
  fi
  rm -f "$tmp_file" 2>/dev/null || true
  umask "$prev_umask"
}

#######################################
# Возвращает JSON-статистику гибридного маршрутизатора.
#######################################
llm_hybrid_get_stats() {
  local stats_file="${LLM_HYBRID_STATS_FILE}"
  if [[ -s "$stats_file" ]]; then
    qjs --std -e '
      try {
        const d = JSON.parse(std.loadFile(scriptArgs[0]) || "{}");
        console.log(JSON.stringify({
          local_decisions: Number(d.local_decisions) || 0,
          cloud_escalations: Number(d.cloud_escalations) || 0,
          offline_fallbacks: Number(d.offline_fallbacks) || 0,
          last_source: String(d.last_source || "none"),
          last_latency_ms: Number(d.last_latency_ms) || 0
        }));
      } catch {
        console.log("{\"local_decisions\":0,\"cloud_escalations\":0,\"offline_fallbacks\":0,\"last_source\":\"none\",\"last_latency_ms\":0}");
      }
    ' "$stats_file" 2>/dev/null
  else
    printf '%s\n' '{"local_decisions":0,"cloud_escalations":0,"offline_fallbacks":0,"last_source":"none","last_latency_ms":0}'
  fi
}

#######################################
# Извлекает и валидирует JSON-решение из вывода agy --output-format json.
# Arguments:
#   $1 - Сырой JSON от agy
#   $2 - Имя модели
# Outputs:
#   Нормализованный JSON на stdout при успехе
#######################################
llm_hybrid_parse_agy_json() {
  local raw_out="$1"
  local model_name="$2"
  qjs --std -e '
    const [raw, model] = scriptArgs;
    const outer = JSON.parse(String(raw || ""));
    if (outer.status && outer.status !== "SUCCESS") {
      throw new Error("agy status " + outer.status);
    }
    let dec = outer.structured_output;
    if (!dec || typeof dec !== "object") {
      const txt = String(outer.response || "")
        .trim()
        .replace(/^```(?:json)?\s*/i, "")
        .replace(/\s*```$/, "");
      dec = JSON.parse(txt);
    }
    const validRoutes = ["local", "cloud", "hybrid"];
    const validActions = ["answer", "run_local_agent", "run_local_ask", "escalate_full"];
    if (!dec || !validRoutes.includes(dec.route) || !validActions.includes(dec.action) || typeof dec.answer !== "string") {
      throw new Error("missing required decision fields");
    }
    const out = {
      ok: true,
      source: "cloud",
      model,
      duration_ms: Math.round((Number(outer.duration_seconds) || 0) * 1000),
      num_turns: Number(outer.num_turns) || 1,
      usage: outer.usage || null,
      route: dec.route,
      confidence: typeof dec.confidence === "number" ? dec.confidence : 0.9,
      action: dec.action,
      reason: String(dec.reason || "cloud_arbitration"),
      answer: dec.answer
    };
    console.log(JSON.stringify(out));
  ' "$raw_out" "$model_name" 2>/dev/null
}

#######################################
# Вызывает agy --print (1-turn fast JSON, затем --json-schema при сбое разбора).
# Arguments:
#   $1 - Вопрос или задача пользователя
#   $2 - Локальный черновик/причина эскалации (необязательно)
#   $3 - Режим (decide|ask|exec)
# Outputs:
#   JSON-вердикт на stdout
#######################################
llm_cloud_decide() {
  local raw_query="${1:-}"
  local raw_hint="${2:-}"
  local mode="${3:-decide}"
  llm_cloud_is_available || return 1

  local clean_query clean_hint
  clean_query="$(printf '%s' "$raw_query" | tr -d '\000-\010\013\014\016-\037' | head -c 1500)"
  clean_hint="$(printf '%s' "$raw_hint" | tr -d '\000-\010\013\014\016-\037' | head -c 240)"
  [[ -n "$clean_query" ]] || return 1

  local ws_dir
  ws_dir="$(llm_hybrid_ensure_ws)"

  local prompt
  prompt="Инструкция: ответь ОДНИМ компактным JSON без markdown и без вызова инструментов по схеме {\"route\":\"local|cloud|hybrid\",\"confidence\":0.0..1.0,\"action\":\"answer|run_local_agent|run_local_ask|escalate_full\",\"reason\":\"кратко <=10 слов\",\"answer\":\"чёткий ответ <=60 слов\"}. Режим: ${mode}."
  if [[ -n "$clean_hint" ]]; then
    prompt="${prompt} Контекст локальной Gemma-3-1B: ${clean_hint}."
  fi
  prompt="${prompt} Запрос: ${clean_query}"

  local raw_json="" parsed="" rc=0
  raw_json="$(
    cd "$ws_dir" && "$LLM_CLOUD_BIN" -p "$prompt" \
      --model "$LLM_CLOUD_MODEL" \
      --effort "$LLM_CLOUD_EFFORT" \
      --mode plan \
      --disable-slash-commands \
      --output-format json \
      --print-timeout "$LLM_CLOUD_TIMEOUT" \
      </dev/null 2>/dev/null
  )" || rc=$?

  if (( rc == 0 )) && [[ -n "$raw_json" ]]; then
    parsed="$(llm_hybrid_parse_agy_json "$raw_json" "$LLM_CLOUD_MODEL" || true)"
    if [[ -n "$parsed" ]]; then
      printf '%s\n' "$parsed"
      return 0
    fi
  fi

  # Повтор только при сбое разбора одношагового JSON: гарантированный --json-schema
  rc=0
  raw_json="$(
    cd "$ws_dir" && "$LLM_CLOUD_BIN" -p "$prompt" \
      --model "$LLM_CLOUD_MODEL" \
      --effort "$LLM_CLOUD_EFFORT" \
      --mode plan \
      --disable-slash-commands \
      --output-format json \
      --print-timeout "$LLM_CLOUD_TIMEOUT" \
      --json-schema "$LLM_HYBRID_SCHEMA" \
      </dev/null 2>/dev/null
  )" || rc=$?

  if (( rc == 0 )) && [[ -n "$raw_json" ]]; then
    parsed="$(llm_hybrid_parse_agy_json "$raw_json" "$LLM_CLOUD_MODEL" || true)"
    if [[ -n "$parsed" ]]; then
      printf '%s\n' "$parsed"
      return 0
    fi
  fi

  return 1
}

#######################################
# Принимает итоговое решение по схеме Local-First:
# сначала оценивает ответ Gemma-3-1B и эскалирует в agy --print лишь при необходимости.
# Arguments:
#   $1 - Вопрос пользователя
#   $2 - Локальный ответ Gemma-3-1B (может быть пуст при --cloud)
#   $3 - Задержка локального этапа (мс)
#   $4 - Режим (ask|exec|decide)
#   $5 - Выбранный шард
#   $6 - Флаг принудительного облака (0 или 1)
# Outputs:
#   Единый JSON вердикта на stdout
#######################################
llm_hybrid_decide_from_local() {
  local query="${1:-}"
  local local_answer="${2:-}"
  local local_ms="${3:-0}"
  local mode="${4:-decide}"
  local shard="${5:-termux}"
  local force_cloud="${6:-0}"

  local ans_file="${LLM_RUNTIME_DIR}/hybrid_ans_$$.txt"
  local prev_umask
  prev_umask="$(umask)"
  umask 077
  mkdir -p "$LLM_RUNTIME_DIR"
  printf '%s' "$local_answer" > "$ans_file"
  umask "$prev_umask"

  local assess_json
  assess_json="$(qjs -m "$LLM_HYBRID_ROUTER_JS" assess --mode="$mode" --query="$query" --answer-file="$ans_file" 2>/dev/null || echo '{"route":"cloud","escalate":true,"confidence":0,"reason":"assess_error"}')"
  rm -f "$ans_file"

  local should_escalate
  should_escalate="$(qjs --std -e 'const a=JSON.parse(scriptArgs[0]); console.log((a.escalate || scriptArgs[1]==="1") ? "1" : "0");' "$assess_json" "$force_cloud" 2>/dev/null || echo "1")"

  if [[ "$should_escalate" == "1" ]]; then
    local c_t0 c_t1 cloud_json=""
    c_t0="$(llm_hybrid_now_ms)"
    cloud_json="$(llm_cloud_decide "$query" "$local_answer" "$mode" || true)"
    c_t1="$(llm_hybrid_now_ms)"
    local cloud_ms=$(( c_t1 - c_t0 ))
    (( cloud_ms < 0 )) && cloud_ms=0

    if [[ -n "$cloud_json" ]]; then
      llm_hybrid_record_stat "cloud" "$cloud_ms"
      qjs --std -e '
        const [cRaw, aRaw, shard, locMs] = scriptArgs;
        const c = JSON.parse(cRaw);
        const a = JSON.parse(aRaw);
        console.log(JSON.stringify({
          source: "cloud",
          engine: c.model,
          escalated: true,
          fallback: null,
          shard,
          local_reason: a.reason,
          route: c.route,
          confidence: c.confidence,
          action: c.action,
          reason: c.reason,
          answer: c.answer,
          local_ms: parseInt(locMs, 10) || 0,
          cloud_ms: c.duration_ms || parseInt(scriptArgs[4], 10) || 0,
          usage: c.usage || null
        }));
      ' "$cloud_json" "$assess_json" "$shard" "$local_ms" "$cloud_ms"
      return 0
    fi

    # Облако недоступно (офлайн / таймаут / 429) -> безопасный откат на локальный ответ
    if [[ -n "$local_answer" ]]; then
      llm_hybrid_record_stat "local_offline" "$local_ms"
      qjs --std -e '
        const [aRaw, ans, shard, locMs] = scriptArgs;
        const a = JSON.parse(aRaw);
        console.log(JSON.stringify({
          source: "local",
          engine: "gemma-3-1b-it",
          escalated: false,
          fallback: "local_offline",
          shard,
          local_reason: a.reason,
          route: "local",
          confidence: a.confidence,
          action: "answer",
          reason: "cloud_unavailable_local_fallback",
          answer: ans,
          local_ms: parseInt(locMs, 10) || 0,
          cloud_ms: 0
        }));
      ' "$assess_json" "$local_answer" "$shard" "$local_ms"
      return 0
    fi

    return 1
  fi

  llm_hybrid_record_stat "local" "$local_ms"
  qjs --std -e '
    const [aRaw, ans, shard, locMs] = scriptArgs;
    const a = JSON.parse(aRaw);
    console.log(JSON.stringify({
      source: "local",
      engine: "gemma-3-1b-it",
      escalated: false,
      fallback: null,
      shard,
      local_reason: a.reason,
      route: "local",
      confidence: a.confidence,
      action: "answer",
      reason: a.reason,
      answer: ans,
      local_ms: parseInt(locMs, 10) || 0,
      cloud_ms: 0
    }));
  ' "$assess_json" "$local_answer" "$shard" "$local_ms"
}

#######################################
# Возвращает очищенный Gemini API-ключ из окружения или файла ~/.config/zerog/gemini_api_key.
# Outputs:
#   Ключ API на stdout (пусто если не задан)
#######################################
llm_get_gemini_api_key() {
  local raw="${GEMINI_API_KEY:-${GOOGLE_API_KEY:-}}"
  if [[ -z "$raw" ]] && [[ -r "$LLM_GEMINI_KEY_FILE" ]]; then
    raw="$(head -n 1 "$LLM_GEMINI_KEY_FILE" 2>/dev/null || true)"
  fi
  printf '%s' "$raw" | tr -d ' \t\r\n"\\'
}

#######################################
# Безопасно сохраняет Gemini API-ключ с правами 0600 (не выводит ключ в stdout).
# Arguments:
#   $1 - Значение ключа (или чтение первой строки из stdin)
#######################################
llm_save_gemini_api_key() {
  local raw="${1:-}"
  if [[ -z "$raw" ]]; then
    IFS= read -r raw || true
  fi
  local clean
  clean="$(printf '%s' "$raw" | tr -d ' \t\r\n"\\')"
  [[ -n "$clean" ]] || return 1

  local dir prev_umask
  dir="$(dirname "$LLM_GEMINI_KEY_FILE")"
  prev_umask="$(umask)"
  umask 077
  mkdir -p "$dir"
  chmod 700 "$dir" 2>/dev/null || true
  install -m 600 /dev/null "$LLM_GEMINI_KEY_FILE"
  printf '%s\n' "$clean" > "$LLM_GEMINI_KEY_FILE"
  umask "$prev_umask"
  return 0
}

#######################################
# Вызывает Gemini Decisions API (v1beta/decisions, 0 выходных токенов) через защищённый curl -K.
# Arguments:
#   $1 - Общий входной контекст (input)
#   $2 - JSON-объект вопросов (questions)
# Outputs:
#   Нормализованный JSON { ok, model, total_output_tokens, answers, usage }
#######################################
llm_decisions_api_call() {
  local raw_input="${1:-}"
  local questions_json="${2:-}"
  [[ "${SIMULATE_OFFLINE:-0}" == "1" ]] && return 1
  [[ "${NO_CLOUD:-0}" == "1" ]] && return 1
  [[ -n "$raw_input" ]] && [[ -n "$questions_json" ]] || return 1

  local api_key
  api_key="$(llm_get_gemini_api_key)"
  [[ -n "$api_key" ]] || return 1

  local clean_input
  clean_input="$(printf '%s' "$raw_input" | tr -d '\000-\010\013\014\016-\037' | head -c 4000)"

  local ws_dir tmp_cfg tmp_req prev_umask rc=0 resp=""
  ws_dir="$(llm_hybrid_ensure_ws)"
  prev_umask="$(umask)"
  umask 077
  tmp_cfg="${LLM_RUNTIME_DIR}/dec_curl_$$.cfg"
  tmp_req="${LLM_RUNTIME_DIR}/dec_req_$$.json"
  install -m 600 /dev/null "$tmp_cfg"
  install -m 600 /dev/null "$tmp_req"
  umask "$prev_umask"

  printf 'header = "x-goog-api-key: %s"\n' "$api_key" > "$tmp_cfg"
  if ! qjs --std -e '
    const [reqPath, model, inp, qRaw] = scriptArgs;
    const payload = {
      model,
      input: inp,
      questions: JSON.parse(qRaw)
    };
    const f = std.open(reqPath, "w");
    f.puts(JSON.stringify(payload));
    f.close();
  ' "$tmp_req" "$LLM_DECISIONS_MODEL" "$clean_input" "$questions_json" 2>/dev/null; then
    rm -f "$tmp_cfg" "$tmp_req"
    return 1
  fi

  resp="$(cd "$ws_dir" && curl -sf --config "$tmp_cfg" -m "$LLM_DECISIONS_TIMEOUT" \
    -X POST "$LLM_DECISIONS_URL" \
    -H 'Content-Type: application/json' \
    --data-binary "@${tmp_req}" \
    </dev/null 2>/dev/null)" || rc=$?
  rm -f "$tmp_cfg" "$tmp_req"

  if (( rc != 0 )) || [[ -z "$resp" ]]; then
    return 1
  fi

  qjs --std -e '
    const [rawResp, model] = scriptArgs;
    const r = JSON.parse(String(rawResp || "{}"));
    if (!r.answers || typeof r.answers !== "object") {
      throw new Error("missing answers");
    }
    const usage = r.usage || {};
    console.log(JSON.stringify({
      ok: true,
      model,
      total_output_tokens: Number(usage.total_output_tokens) || 0,
      answers: r.answers,
      usage
    }));
  ' "$resp" "$LLM_DECISIONS_MODEL" 2>/dev/null
}

#######################################
# Быстрый классификатор маршрута через gemini-decision-1 (local_kb | local_agent | cloud_answer + shard).
# Arguments:
#   $1 - Запрос пользователя
# Outputs:
#   JSON { route_target, target_confidence, shard, total_output_tokens, input_tokens }
#######################################
llm_decision1_preroute() {
  local query="${1:-}"
  local q_json
  q_json='{
    "target": {
      "type": "choice",
      "instructions": "Select where to route this request:",
      "criteria": {
        "local_kb": "Direct fact/command question about Termux, ZeroG 0g CLI, POCO X4 Pro hardware, Android ADB, offline viewer/MCP software, or CodeSpeak specs.",
        "local_agent": "Multi-step local task requiring file search, shell execution, log audit, or writing local files on device.",
        "cloud_answer": "General programming, architecture/refactoring, math, or external world questions outside local Termux/ZeroG docs."
      }
    },
    "shard": {
      "type": "choice",
      "instructions": "Pick the closest ZeroG knowledge shard:",
      "criteria": {
        "termux": "Termux shell, pkg/apt, paths ($HOME, $PREFIX, $TMPDIR), /sdcard FUSE limits, qjs.",
        "zerog": "ZeroG 0g CLI, agy, md viewer, process/task supervisor, Phantom Process Killer, GitHub REST client.",
        "device": "POCO X4 Pro 5G hardware, Kryo Gold CPU 6,7, RAM, battery, thermal, Adreno 619.",
        "software": "darkhttpd web viewer, poco-mcp, agy-smart, agy-doctor, skills and local utilities.",
        "adb": "Wireless ADB connect, unlock-phantom, adb-manager-mcp.",
        "codespeak": "CodeSpeak .cs.md specs, Spindle requirements.json, agy-codespeak-specs, @codespeak/helper."
      }
    }
  }'

  local res
  res="$(llm_decisions_api_call "$query" "$q_json" || true)"
  [[ -n "$res" ]] || return 1

  qjs --std -e '
    const r = JSON.parse(scriptArgs[0]);
    const t = r.answers?.target || {};
    const s = r.answers?.shard || {};
    const conf = Number(t.confidence) || 0;
    if (!t.choice || conf < 0.50) throw new Error("low confidence");
    console.log(JSON.stringify({
      route_target: t.choice,
      target_confidence: conf,
      shard: String(s.choice || "termux"),
      shard_confidence: Number(s.confidence) || 0,
      total_output_tokens: Number(r.total_output_tokens) || 0,
      input_tokens: Number(r.usage?.total_input_tokens) || 0
    }));
  ' "$res" 2>/dev/null
}

#######################################
# Безопасно собирает телеметрию устройства для системного триажа (учитывая SELinux Android).
#######################################
llm_triage_collect_telemetry() {
  local mem_file="${LLM_MEMINFO_PATH:-/proc/meminfo}"
  local up_str mem_str procs_str daemon_st="STOPPED"
  up_str="$(uptime 2>/dev/null | tr -d '\r' || echo "uptime unavailable")"
  mem_str="$(awk '/^(MemTotal|MemAvailable):/ {printf "%s=%s%s ", $1, $2, $3}' "$mem_file" 2>/dev/null || echo "meminfo unavailable")"
  procs_str="$("${LLM_HYBRID_TASKMGR_DIR}/bin/tm" ps --sort-by=cpu 2>/dev/null | head -n 5 | tr '\n' ';' || echo "ps unavailable")"
  if declare -f llm_daemon_is_healthy >/dev/null 2>&1 && llm_daemon_is_healthy; then
    daemon_st="RUNNING"
  fi
  printf 'Termux Telemetry: %s | %s | llm_daemon=%s | TopProcs: %s\n' \
    "$up_str" "$mem_str" "$daemon_st" "$procs_str"
}

#######################################
# Офлайн-эвристика системного триажа при отсутствии ключа/сети.
#######################################
llm_triage_local_heuristic() {
  local text="${1:-}"
  qjs --std -e '
    const txt = String(scriptArgs[0] || "").toLowerCase();
    let act = "ignore";
    let sev = 0.2;
    let conf = 0.78;
    const critKill = /(hang|freeze|oom|out of memory|завис|критичес|9[5-9]°?c|100°?c|fork\s*bomb)/i;
    const ecoLoad = /(9[0-9]%|100%|7[5-9]°?c|8[0-9]°?c|9[0-9]°?c|перегрев|компил|троттл|cpu.*high|llama-server|нагруз)/i;
    if (critKill.test(txt) && !ecoLoad.test(txt)) {
      act = "kill_process";
      sev = 1.9;
      conf = 0.85;
    } else if (ecoLoad.test(txt)) {
      act = "throttle_eco";
      sev = 1.6;
      conf = 0.86;
    }
    console.log(JSON.stringify({
      source: "local",
      fallback: "local_triage",
      action_required: act,
      severity: sev,
      confidence: conf,
      probabilities: null,
      total_output_tokens: 0
    }));
  ' "$text"
}

#######################################
# Принимает системное решение (ignore | throttle_eco | kill_process) через gemini-decision-1.
# Arguments:
#   $1 - Описание состояния/логов (если пусто — автосбор телеметрии устройства)
#   $2 - Применять безопасное действие throttle_eco (--apply: 0 или 1)
# Outputs:
#   JSON вердикта на stdout
#######################################
llm_triage_decide() {
  local raw_input="${1:-}"
  local do_apply="${2:-0}"
  local input_summary="$raw_input"
  if [[ -z "$input_summary" ]]; then
    input_summary="$(llm_triage_collect_telemetry)"
  fi

  local q_json
  q_json='{
    "action_required": {
      "type": "choice",
      "instructions": "Выберите оптимальный уровень реагирования системы Termux Android (без root):",
      "criteria": {
        "ignore": "Кратковременный штатный пик нагрузки, вмешательство не требуется.",
        "throttle_eco": "Высокая нагрузка CPU или нагрев (вкл. фоновую компиляцию/инференс): остановить резидентный LLM-демон, перевести фон на ядра Silver и снять WakeLock (0g system eco).",
        "kill_process": "Критическое аварийное зависание или бесконтрольный runaway-процесс, требующий принудительного завершения пользовательского PID (0g process kill)."
      }
    },
    "severity": {
      "type": "score",
      "instructions": "Оцените критичность инцидента на смартфоне:",
      "criteria": [
        "Норма: безопасная рабочая температура и нагрузка.",
        "Повышенная нагрузка: рекомендуется eco-режим или ограничение фоновых задач.",
        "Критическая перегрузка: высокий риск перегрева/OOM, нужно немедленное вмешательство."
      ]
    }
  }'

  local t0 t1 api_res=""
  t0="$(llm_hybrid_now_ms)"
  api_res="$(llm_decisions_api_call "$input_summary" "$q_json" || true)"
  t1="$(llm_hybrid_now_ms)"
  local lat_ms=$(( t1 - t0 ))
  (( lat_ms < 0 )) && lat_ms=0

  local parsed_base=""
  if [[ -n "$api_res" ]]; then
    parsed_base="$(qjs --std -e '
      const r = JSON.parse(scriptArgs[0]);
      const a = r.answers?.action_required || {};
      const s = r.answers?.severity || {};
      if (!a.choice) throw new Error("missing choice");
      console.log(JSON.stringify({
        source: "gemini-decision-1",
        fallback: null,
        action_required: String(a.choice),
        severity: Number(s.score) || 0,
        confidence: Number(a.confidence) || 0,
        probabilities: a.probabilities || null,
        total_output_tokens: Number(r.total_output_tokens) || 0
      }));
    ' "$api_res" 2>/dev/null || true)"
    [[ -n "$parsed_base" ]] && llm_hybrid_record_stat "cloud" "$lat_ms"
  fi

  if [[ -z "$parsed_base" ]]; then
    parsed_base="$(llm_triage_local_heuristic "$input_summary")"
    llm_hybrid_record_stat "local_offline" "$lat_ms"
  fi

  local rec_cmd="none" action_req applied="false" apply_note="advisory_only"
  action_req="$(qjs --std -e 'console.log(JSON.parse(scriptArgs[0]).action_required);' "$parsed_base" 2>/dev/null || echo "ignore")"

  case "$action_req" in
    throttle_eco)
      rec_cmd="0g system eco"
      if [[ "$do_apply" == "1" ]]; then
        "${LLM_HYBRID_TASKMGR_DIR}/bin/0g" system eco >/dev/null 2>&1 || true
        applied="true"
        apply_note="executed_0g_system_eco"
      fi
      ;;
    kill_process)
      rec_cmd="0g process list --sort-by=cpu"
      apply_note="manual_pid_review_required"
      ;;
    *)
      rec_cmd="none"
      apply_note="no_action_needed"
      ;;
  esac

  qjs --std -e '
    const [baseRaw, summary, recCmd, appliedStr, note, latStr] = scriptArgs;
    const b = JSON.parse(baseRaw);
    console.log(JSON.stringify({
      ...b,
      recommended_command: recCmd,
      applied: appliedStr === "true",
      apply_note: note,
      latency_ms: parseInt(latStr, 10) || 0,
      input_summary: summary.slice(0, 300)
    }));
  ' "$parsed_base" "$input_summary" "$rec_cmd" "$applied" "$apply_note" "$lat_ms"
}
