#!/data/data/com.termux/files/usr/bin/bash
# TDD Phase 5: Local-First Fast Decision & Hybrid agy --print Escalation
set -euo pipefail

TASKMGR_DIR="$HOME/taskmgr"
ROUTER_JS="$TASKMGR_DIR/lib/llm_router.js"
HYBRID_SH="$TASKMGR_DIR/lib/llm_hybrid.sh"
MICROAGY="$TASKMGR_DIR/bin/microagy"
ZEROG_BIN="$TASKMGR_DIR/bin/0g"
MOCK_SERVER="$TASKMGR_DIR/tests/helpers/mock_llama_server.js"
TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
umask 077
TEST_DIR="$(mktemp -d "$TMP_BASE/test_llm_hybrid.XXXXXX")"

export TASKMGR_STATE_DIR="$TEST_DIR/state"
export LLM_RUNTIME_DIR="$TEST_DIR/runtime"
export LLM_SOCK_PATH="$LLM_RUNTIME_DIR/llama.sock"
export LLM_LOCK_FILE="$LLM_RUNTIME_DIR/infer.lock"
export LLM_SLOT_SAVE_DIR="$TEST_DIR/slots"
export LLM_MODELS_INI="$TEST_DIR/models.ini"
export LLM_DEFAULT_MODEL="$TEST_DIR/fast1b.gguf"
export LLM_HYBRID_STATS_FILE="$LLM_RUNTIME_DIR/hybrid_stats.json"
export GEMINI_API_KEY="" GOOGLE_API_KEY="" LLM_GEMINI_KEY_FILE="$TEST_DIR/no_gemini_key"
printf 'GGUF_DUMMY' > "$LLM_DEFAULT_MODEL"
printf 'MemTotal:        5567604 kB\nMemAvailable:    2400000 kB\n' > "$TEST_DIR/meminfo_ok"
export LLM_MEMINFO_PATH="$TEST_DIR/meminfo_ok"

cat << EOF > "$LLM_MODELS_INI"
[fast-1b]
model = $LLM_DEFAULT_MODEL
ctx-size = 6144
parallel = 2
kv-unified-per-slot = 3072
sleep-idle-seconds = 300
min-mem-mb = 1350
EOF

MOCK_PID=""
cleanup() {
  if [[ -n "$MOCK_PID" ]] && kill -0 "$MOCK_PID" 2>/dev/null; then
    kill -TERM "$MOCK_PID" 2>/dev/null || true
    sleep 0.2
    kill -KILL "$MOCK_PID" 2>/dev/null || true
  fi
  rm -rf "$TEST_DIR"
}
trap cleanup EXIT

PASS=0
FAIL=0
assert_ok() {
  local cond="$1" msg="$2"
  if eval "$cond"; then
    echo "✓ PASS: $msg"
    PASS=$((PASS + 1))
  else
    echo "✗ FAIL: $msg"
    FAIL=$((FAIL + 1))
  fi
}

echo "=== Hybrid Fast-Decision & agy --print Escalation TDD Suite ==="

assert_ok "[ -f '$HYBRID_SH' ]" "lib/llm_hybrid.sh exists"

# Fake agy CLI stub to measure cloud invocations and assert safe workspace/flags
FAKE_AGY="$TEST_DIR/fake_agy"
AGY_COUNT_FILE="$TEST_DIR/agy_calls.count"
AGY_LOG_FILE="$TEST_DIR/agy_calls.log"
printf '0\n' > "$AGY_COUNT_FILE"
cat << 'EOF' > "$FAKE_AGY"
#!/data/data/com.termux/files/usr/bin/bash
set -e
cnt="$(cat "$FAKE_AGY_COUNT_FILE" 2>/dev/null || echo 0)"
printf '%s\n' $((cnt + 1)) > "$FAKE_AGY_COUNT_FILE"
{
  printf 'PWD=%s\n' "$PWD"
  printf 'ARGS='
  printf '%s|' "$@"
  printf '\n'
} >> "$FAKE_AGY_LOG_FILE"

mode="${FAKE_AGY_MODE:-json1}"
if [[ "$mode" == "fail" ]]; then
  exit 1
fi
has_schema=0
for a in "$@"; do
  [[ "$a" == "--json-schema" ]] && has_schema=1
done

if [[ "$mode" == "bad_then_schema" ]] && (( has_schema == 0 )); then
  printf '%s\n' '{"conversation_id":"c1","status":"SUCCESS","response":"not json text","duration_seconds":1.2,"num_turns":1,"usage":{"input_tokens":100,"output_tokens":10,"total_tokens":110}}'
  exit 0
fi

if (( has_schema == 1 )); then
  printf '%s\n' '{"conversation_id":"c2","status":"SUCCESS","response":"ok","duration_seconds":2.1,"num_turns":2,"structured_output":{"route":"cloud","confidence":0.96,"action":"answer","reason":"escalated_schema","answer":"Откройте Настройки -> Экран -> Цветовая схема."},"usage":{"input_tokens":200,"output_tokens":30,"total_tokens":230}}'
else
  printf '%s\n' '{"conversation_id":"c3","status":"SUCCESS","response":"{\"route\":\"cloud\",\"confidence\":0.94,\"action\":\"answer\",\"reason\":\"escalated_fast\",\"answer\":\"Используйте Настройки -> Экран -> Цветовая схема.\"}","duration_seconds":1.5,"num_turns":1,"usage":{"input_tokens":150,"output_tokens":25,"total_tokens":175}}'
fi
EOF
chmod +x "$FAKE_AGY"
export FAKE_AGY_COUNT_FILE="$AGY_COUNT_FILE"
export FAKE_AGY_LOG_FILE="$AGY_LOG_FILE"
export LLM_CLOUD_BIN="$FAKE_AGY"

# 1. Router confidence assessment checks
if qjs -m "$ROUTER_JS" assess --help >/dev/null 2>&1 || qjs -m "$ROUTER_JS" assess --query="q" --answer="pkg install htop" >/dev/null 2>&1; then
  A_OK="$(qjs -m "$ROUTER_JS" assess --mode=ask --query="как установить htop?" --answer="Выполните pkg install htop в Termux." 2>/dev/null || true)"
  A_REF="$(qjs -m "$ROUTER_JS" assess --mode=ask --query="что такое квантовая телепортация?" --answer="Не знаю — я помогаю только с Termux и ZeroG." 2>/dev/null || true)"
  A_EMP="$(qjs -m "$ROUTER_JS" assess --mode=ask --query="проверь статус" --answer="" 2>/dev/null || true)"
  A_HEAVY="$(qjs -m "$ROUTER_JS" assess --mode=decide --query="сделай рефакторинг всего проекта и архитектуры" --answer="Проверьте файлы." 2>/dev/null || true)"

  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.escalate!==false||r.route!==\"local\") throw 1;' \"\$A_OK\"" "assess keeps confident local KB answer local (escalate=false)"
  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.escalate!==true||r.route!==\"cloud\"||r.reason!==\"local_refusal\") throw 1;' \"\$A_REF\"" "assess triggers cloud escalation on local refusal"
  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.escalate!==true||r.reason!==\"local_empty\") throw 1;' \"\$A_EMP\"" "assess triggers cloud escalation on empty local output"
  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.escalate!==true||r.complexity!==\"heavy\") throw 1;' \"\$A_HEAVY\"" "assess flags heavy multi-file architectural request for cloud escalation"
else
  assert_ok "false" "llm_router.js supports assess command"
fi

# 2. ShellCheck & static security checks on llm_hybrid.sh
if [[ -f "$HYBRID_SH" ]]; then
  if command -v shellcheck >/dev/null 2>&1; then
    assert_ok "shellcheck -x -S warning '$HYBRID_SH' >/dev/null 2>&1" "lib/llm_hybrid.sh passes shellcheck -S warning"
  fi
  assert_ok "grep -q 'agy-smart' '$HYBRID_SH'" "lib/llm_hybrid.sh explicitly guards against invoking agy-smart recursively"
fi

# 3. End-to-end mocked daemon + fake agy Local-First flows
if [[ -f "$HYBRID_SH" ]]; then
  SOCK="$LLM_SOCK_PATH"
  LOG="$TEST_DIR/hybrid_mock.jsonl"
  SCRIPT="$TEST_DIR/hybrid_script.json"
  cat << 'EOF' > "$SCRIPT"
[
  { "content": "Выполните pkg install htop в Termux.", "cache_n": 100, "prompt_n": 12, "pred_n": 10 },
  { "content": "Не знаю — я помогаю только с Termux, Android и ZeroG.", "cache_n": 120, "prompt_n": 14, "pred_n": 14 },
  { "content": "Не знаю — данных недостаточно.", "cache_n": 120, "prompt_n": 14, "pred_n": 8 },
  { "content": "Частичный локальный ответ по настройке экрана HyperOS.", "cache_n": 100, "prompt_n": 14, "pred_n": 12 },
  { "content": "Не знаю — уточню в облаке.", "cache_n": 120, "prompt_n": 14, "pred_n": 10 }
]
EOF
  mkdir -p "$LLM_RUNTIME_DIR"
  chmod 700 "$LLM_RUNTIME_DIR"
  node "$MOCK_SERVER" --socket "$SOCK" --log "$LOG" --script "$SCRIPT" --slots-dir "$LLM_SLOT_SAVE_DIR" >"$TEST_DIR/mock.out" 2>&1 &
  MOCK_PID=$!
  for _ in $(seq 1 30); do
    [[ -S "$SOCK" ]] && curl -sf --unix-socket "$SOCK" http://localhost/health >/dev/null 2>&1 && break
    sleep 0.1
  done

  # Case A: Confident local answer -> 0 cloud calls!
  DEC_LOCAL="$(LLM_DAEMON=1 "$ZEROG_BIN" ai decide --json "как установить htop?" 2>/dev/null || true)"
  CALLS_AFTER_LOCAL="$(cat "$AGY_COUNT_FILE")"
  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.source!==\"local\"||r.escalated!==false||!r.answer.includes(\"pkg install htop\")) throw 1;' \"\$DEC_LOCAL\"" "0g ai decide resolves confident KB query locally"
  assert_ok "[ \"\$CALLS_AFTER_LOCAL\" = \"0\" ]" "Local-First uses 0 cloud calls when Gemma-3-1B answers confidently (calls=$CALLS_AFTER_LOCAL)"

  # Case B: Local refusal -> escalates automatically to agy -p (1-turn fast JSON in scratch ws)
  DEC_CLOUD="$(LLM_DAEMON=1 "$ZEROG_BIN" ai decide --json "как сменить цвет экрана HyperOS?" 2>/dev/null || true)"
  CALLS_AFTER_CLOUD="$(cat "$AGY_COUNT_FILE")"
  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.source!==\"cloud\"||r.escalated!==true||!r.answer.includes(\"Цветовая схема\")) throw 1;' \"\$DEC_CLOUD\"" "0g ai decide escalates automatically to agy -p on local refusal"
  assert_ok "[ \"\$CALLS_AFTER_CLOUD\" = \"1\" ]" "Escalation invoked fake agy exactly once"
  assert_ok "grep -q -- '--model|gemini-3.8-flash-low' '$AGY_LOG_FILE' && grep -q -- '--output-format|json' '$AGY_LOG_FILE' && grep -q -- '--disable-slash-commands' '$AGY_LOG_FILE'" "Cloud call uses fast non-interactive agy flags (--model gemini-3.8-flash-low --output-format json --disable-slash-commands)"
  assert_ok "grep -q \"PWD=$LLM_RUNTIME_DIR/agy_decide_ws\" '$AGY_LOG_FILE'" "Cloud call executes inside isolated scratch workspace under LLM_RUNTIME_DIR (avoiding heavy $HOME context)"

  # Case C: Non-JSON 1-turn response falls back to --json-schema automatically
  FAKE_AGY_MODE=bad_then_schema
  export FAKE_AGY_MODE
  DEC_SCHEMA="$(LLM_DAEMON=1 "$ZEROG_BIN" ai decide --json "непонятный вопрос" 2>/dev/null || true)"
  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.source!==\"cloud\"||r.reason!==\"escalated_schema\") throw 1;' \"\$DEC_SCHEMA\"" "Malformed 1-turn cloud output retries automatically with --json-schema structured_output"

  # Case D: Cloud offline / failure on escalation-flagged query gracefully falls back to local output
  FAKE_AGY_MODE=fail
  export FAKE_AGY_MODE
  DEC_OFFLINE="$(SIMULATE_OFFLINE=1 LLM_DAEMON=1 "$ZEROG_BIN" ai decide --json "сделай рефакторинг всего проекта настройка экрана" 2>/dev/null || true)"
  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.source!==\"local\"||r.fallback!==\"local_offline\"||!r.answer.includes(\"Частичный локальный ответ\")) throw 1;' \"\$DEC_OFFLINE\"" "Offline/failed agy falls back cleanly to local answer (fallback=local_offline)"

  # Case E: Hybrid flag on ask (--hybrid) + --cloud + help output + option injection guard + stats telemetry
  FAKE_AGY_MODE=json1
  export FAKE_AGY_MODE
  HYB_ASK="$(LLM_DAEMON=1 "$MICROAGY" --hybrid --max-tokens=60 -- "--dangerously-skip-permissions тест" 2>/dev/null || true)"
  assert_ok "[ -n \"\$HYB_ASK\" ] && echo \"\$HYB_ASK\" | grep -q 'Цветовая схема' && ! grep -q '|ARGS=.*|--dangerously-skip-permissions|' '$AGY_LOG_FILE'" "microagy --hybrid escalates and blocks leading-dash option injection into agy"
  FORCE_CLOUD_OUT="$(LLM_DAEMON=1 "$ZEROG_BIN" ai decide --cloud --json "короткий вопрос" 2>/dev/null || true)"
  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.source!==\"cloud\"||r.escalated!==true) throw 1;' \"\$FORCE_CLOUD_OUT\"" "0g ai decide --cloud triggers fast agy --print directly"
  assert_ok "\"$ZEROG_BIN\" ai --help | grep -q 'decide'" "0g ai --help documents new decide subcommand"
  SYS_JSON="$("$ZEROG_BIN" system status --format=json 2>/dev/null || true)"
  assert_ok "qjs -e 'const d=JSON.parse(scriptArgs[0]); if(!d.ai_hybrid||typeof d.ai_hybrid.local_decisions!==\"number\"||typeof d.ai_hybrid.cloud_escalations!==\"number\") throw 1;' \"\$SYS_JSON\"" "0g system status --format=json exports ai_hybrid decision counters"
fi

echo "------------------------------------------------------------"
echo "Hybrid Fast-Decision TDD Results: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"

[ "$FAIL" -eq 0 ] || exit 1
