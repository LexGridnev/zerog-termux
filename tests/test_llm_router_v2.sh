#!/data/data/com.termux/files/usr/bin/bash
# TDD Phase 2: KV-Slot Routing (id_slot 0 vs 1), Multi-Turn Chat Memory, Preset Router & Cold Fallback
set -euo pipefail

TASKMGR_DIR="$HOME/taskmgr"
ROUTER_JS="$TASKMGR_DIR/lib/llm_router.js"
CLIENT_SH="$TASKMGR_DIR/lib/llm_client.sh"
MICROAGY="$TASKMGR_DIR/bin/microagy"
MOCK_SERVER="$TASKMGR_DIR/tests/helpers/mock_llama_server.js"
TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
umask 077
TEST_DIR="$(mktemp -d "$TMP_BASE/test_llm_router.XXXXXX")"

export TASKMGR_STATE_DIR="$TEST_DIR/state"
export LLM_RUNTIME_DIR="$TEST_DIR/runtime"
export LLM_SOCK_PATH="$LLM_RUNTIME_DIR/llama.sock"
export LLM_LOCK_FILE="$LLM_RUNTIME_DIR/infer.lock"
export LLM_SLOT_SAVE_DIR="$TEST_DIR/slots"
export LLM_MODELS_INI="$TEST_DIR/models.ini"
export LLM_DEFAULT_MODEL="$TEST_DIR/fast1b.gguf"
printf 'GGUF_DUMMY' > "$LLM_DEFAULT_MODEL"
printf 'MemTotal:        5567604 kB\nMemAvailable:    2400000 kB\n' > "$TEST_DIR/meminfo_ok"
export LLM_MEMINFO_PATH="$TEST_DIR/meminfo_ok"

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

echo "=== Phase 2 TDD: KV-Slots, Chat Memory, Preset Router & Fallback ==="

assert_ok "[ -f '$ROUTER_JS' ]" "lib/llm_router.js exists"
assert_ok "[ -f '$CLIENT_SH' ]" "lib/llm_client.sh exists"

if [[ -f "$ROUTER_JS" ]] && [[ -f "$CLIENT_SH" ]]; then
  if command -v shellcheck >/dev/null 2>&1; then
    assert_ok "shellcheck -x -S warning '$CLIENT_SH' >/dev/null 2>&1" "lib/llm_client.sh passes shellcheck -S warning"
  fi

  # 1. Preset validation & path-traversal security in models.ini
  cat << EOF > "$LLM_MODELS_INI"
[fast-1b]
model = $LLM_DEFAULT_MODEL
ctx-size = 6144
parallel = 2
kv-unified-per-slot = 3072
sleep-idle-seconds = 300
min-mem-mb = 1350

[bad-trav]
model = $HOME/../.ssh/id_rsa
EOF

  PRESET_JSON="$(qjs -m "$ROUTER_JS" resolve fast-1b 2>/dev/null || true)"
  assert_ok "qjs -e 'const p=JSON.parse(scriptArgs[0]); if(!p.valid||p.name!==\"fast-1b\"||p.ctx_size!==6144||p.kv_per_slot!==3072) throw 1;' \"\$PRESET_JSON\"" "Router resolves fast-1b preset from models.ini"
  assert_ok "! qjs -m '$ROUTER_JS' resolve bad-trav >/dev/null 2>&1" "Router blocks preset containing path traversal / sensitive path"
  assert_ok "! qjs -m '$ROUTER_JS' resolve unknown-preset >/dev/null 2>&1" "Router exits non-zero on unknown preset"

  # 2. Task & slot router check
  R_KB="$(qjs -m "$ROUTER_JS" route-task "как установить htop в termux" 2>/dev/null || true)"
  R_CHAT="$(qjs -m "$ROUTER_JS" route-task "проведи многошаговый аудит скриптов" --mode=chat 2>/dev/null || true)"
  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.slot!==0||r.preset!==\"fast-1b\") throw 1;' \"\$R_KB\"" "route-task assigns KB question to id_slot=0 (fast-1b)"
  assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.slot!==1) throw 1;' \"\$R_CHAT\"" "route-task assigns chat/agent session to id_slot=1"

  # 3. Warm daemon UDS inference: slot 0 (ask) vs slot 1 (chat memory)
  SOCK="$LLM_SOCK_PATH"
  LOG="$TEST_DIR/router_reqs.jsonl"
  SCRIPT="$TEST_DIR/chat_script.json"
  cat << 'EOF' > "$SCRIPT"
[
  { "content": "Используйте 0g system eco для экономии заряда.", "cache_n": 0, "prompt_n": 180, "pred_n": 14 },
  { "content": "Я запомнил, речь о 0g system status.", "cache_n": 140, "prompt_n": 24, "pred_n": 12 },
  { "content": "На предыдущем шаге мы обсуждали 0g system status.", "cache_n": 180, "prompt_n": 18, "pred_n": 15 }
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

  # Test ask via warm UDS daemon (id_slot=0, cache_prompt=true) and disk .slot persistence
  ASK_OUT="$(LLM_DAEMON=1 "$MICROAGY" --model=fast-1b -n 40 "как включить eco?" 2>/dev/null || true)"
  assert_ok "echo \"\$ASK_OUT\" | grep -q '0g system eco'" "microagy ask executes through warm UDS daemon when healthy"
  assert_ok "ls '$LLM_SLOT_SAVE_DIR'/kb-*.bin >/dev/null 2>&1 && grep -q 'slots/0' '$LOG'" "Warm ask auto-saves reusable q8_0 KV slot snapshot to slot-save-dir"

  # Test multi-turn interactive chat retains history in payload sent to id_slot=1
  CHAT_OUT="$(printf 'что такое 0g system status?\nчто мы только что обсуждали?\nexit\n' | LLM_DAEMON=1 "$MICROAGY" chat 2>/dev/null || true)"
  assert_ok "echo \"\$CHAT_OUT\" | grep -q '0g system status' && grep -q '\"id_slot\":0' '$LOG' && grep -q '\"id_slot\":1' '$LOG'" "ask uses id_slot=0 and interactive chat uses id_slot=1 with warm KV reuse"
  assert_ok "tail -n 1 '$LOG' | grep -q '0g system status'" "Second chat turn includes prior turn context in prompt/messages (conversation memory)"

  # 4. Cold fallback verification when LLM_DAEMON=0
  STUB_BIN_DIR="$TEST_DIR/bin"
  mkdir -p "$STUB_BIN_DIR"
  cat << 'EOF' > "$STUB_BIN_DIR/llama-completion"
#!/data/data/com.termux/files/usr/bin/bash
printf '\nmodel\nCOLD_FALLBACK_OK\n[end of text]\n'
EOF
  cat << 'EOF' > "$STUB_BIN_DIR/llama-tokenize"
#!/data/data/com.termux/files/usr/bin/bash
echo "Total number of tokens: 100"
EOF
  chmod +x "$STUB_BIN_DIR/llama-completion" "$STUB_BIN_DIR/llama-tokenize"
  COLD_OUT="$(PATH="$STUB_BIN_DIR:$PATH" LLM_DAEMON=0 "$MICROAGY" -n 20 "проверка fallback" 2>/dev/null || true)"
  assert_ok "echo \"\$COLD_OUT\" | grep -q 'COLD_FALLBACK_OK'" "LLM_DAEMON=0 cleanly falls back to cold llama-completion"
fi

echo "------------------------------------------------------------"
echo "Phase 2 Router & Slots TDD Results: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"
[ "$FAIL" -eq 0 ] || exit 1
