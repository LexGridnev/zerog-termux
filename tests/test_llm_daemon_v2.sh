#!/data/data/com.termux/files/usr/bin/bash
# TDD Phase 1: Resident llama-server Unix-Socket Daemon, Flock/OOM Guard & Eco Mode
set -euo pipefail

TASKMGR_DIR="$HOME/taskmgr"
DAEMON_LIB="$TASKMGR_DIR/lib/llm_daemon.sh"
ZEROG_BIN="$TASKMGR_DIR/bin/0g"
MOCK_SERVER="$TASKMGR_DIR/tests/helpers/mock_llama_server.js"
TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
umask 077
TEST_DIR="$(mktemp -d "$TMP_BASE/test_llm_daemon.XXXXXX")"

export TASKMGR_STATE_DIR="$TEST_DIR/state"
export LLM_RUNTIME_DIR="$TEST_DIR/runtime"
export LLM_SOCK_PATH="$LLM_RUNTIME_DIR/llama.sock"
export LLM_LOCK_FILE="$LLM_RUNTIME_DIR/infer.lock"
export LLM_SLOT_SAVE_DIR="$TEST_DIR/slots"
export LLM_MODELS_INI="$TEST_DIR/models.ini"
export LLM_DEFAULT_MODEL="$TEST_DIR/fake-model.gguf"
printf 'GGUF_DUMMY' > "$LLM_DEFAULT_MODEL"

cleanup() {
  if [[ -f "$DAEMON_LIB" ]]; then
    # shellcheck disable=SC1090
    source "$DAEMON_LIB" >/dev/null 2>&1 || true
    llm_daemon_stop >/dev/null 2>&1 || true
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

echo "=== Phase 1 TDD: Resident Daemon, Lock/OOM Guard & Eco Shutdown ==="

assert_ok "[ -f '$DAEMON_LIB' ]" "lib/llm_daemon.sh exists"

if [[ -f "$DAEMON_LIB" ]]; then
  if command -v shellcheck >/dev/null 2>&1; then
    assert_ok "shellcheck -x -S warning '$DAEMON_LIB' >/dev/null 2>&1" "lib/llm_daemon.sh passes shellcheck -S warning"
  fi

  # shellcheck disable=SC1090
  source "$DAEMON_LIB"

  # 1. Runtime dir permissions (0700)
  llm_ensure_runtime_dir
  PERMS="$(stat -c '%a' "$LLM_RUNTIME_DIR" 2>/dev/null || echo 000)"
  assert_ok "[ \"\$PERMS\" = '700' ]" "Runtime socket directory enforced with mode 0700 (got $PERMS)"

  # 2. MemAvailable OOM preflight gate
  LOW_MEM="$TEST_DIR/meminfo_low"
  OK_MEM="$TEST_DIR/meminfo_ok"
  printf 'MemTotal:        5567604 kB\nMemAvailable:     900000 kB\n' > "$LOW_MEM"
  printf 'MemTotal:        5567604 kB\nMemAvailable:    2400000 kB\n' > "$OK_MEM"
  assert_ok "! LLM_MEMINFO_PATH='$LOW_MEM' llm_check_mem_budget 1350 >/dev/null 2>&1" "Preflight rejects low MemAvailable (<1350 MB)"
  assert_ok "LLM_MEMINFO_PATH='$OK_MEM' llm_check_mem_budget 1350 >/dev/null 2>&1" "Preflight allows start when MemAvailable >= 1350 MB"

  # 3. Single-flight flock exclusion
  LOCK_TRACE="$TEST_DIR/lock_trace.txt"
  (
    llm_with_lock bash -c "echo '1_START' >> '$LOCK_TRACE'; sleep 0.4; echo '1_END' >> '$LOCK_TRACE'"
  ) &
  LP1=$!
  sleep 0.1
  (
    llm_with_lock bash -c "echo '2_START' >> '$LOCK_TRACE'; echo '2_END' >> '$LOCK_TRACE'"
  ) &
  LP2=$!
  wait "$LP1" "$LP2"
  LOCK_ORDER="$(tr '\n' ',' < "$LOCK_TRACE")"
  assert_ok "[ \"\$LOCK_ORDER\" = '1_START,1_END,2_START,2_END,' ]" "flock serializes concurrent inference tasks cleanly ($LOCK_ORDER)"

  # 4. Server argv flags (Kryo Gold, unified q8_0 KV, sleep-idle-seconds, UDS)
  ARGS_STR="$(llm_build_server_args "$LLM_DEFAULT_MODEL" 6144 2 3072 300 | tr '\n' ' ')"
  assert_ok "echo \"\$ARGS_STR\" | grep -q -- '--host $LLM_SOCK_PATH'" "Server args bind Unix domain socket"
  assert_ok "echo \"\$ARGS_STR\" | grep -q -- '-Cr 6-7' && echo \"\$ARGS_STR\" | grep -q -- '--cpu-strict 1' && echo \"\$ARGS_STR\" | grep -q -- '-t 2'" "Server args enforce Kryo Gold CPU pinning (-Cr 6-7 --cpu-strict 1 -t 2)"
  assert_ok "echo \"\$ARGS_STR\" | grep -q -- '-c 6144' && echo \"\$ARGS_STR\" | grep -q -- '-np 2' && echo \"\$ARGS_STR\" | grep -q -- '--kv-unified-per-slot 3072' && echo \"\$ARGS_STR\" | grep -q -- '--swa-full'" "Server args set unified 2-slot context (6144 total / 3072 per slot) with --swa-full"
  assert_ok "echo \"\$ARGS_STR\" | grep -q -- '-ctk q8_0' && echo \"\$ARGS_STR\" | grep -q -- '-ctv q8_0' && echo \"\$ARGS_STR\" | grep -q -- '--sleep-idle-seconds 300'" "Server args enable q8_0 KV quantization and 300s idle auto-sleep"

  # 5. Fake llama-server binary test: start, status, slots, CLI 0g ai daemon, eco stop
  FAKE_BIN="$TEST_DIR/fake-llama-server"
  cat << EOF > "$FAKE_BIN"
#!/data/data/com.termux/files/usr/bin/bash
sock=""
for ((i=1; i<=\$#; i++)); do
  arg="\${!i}"
  if [[ "\$arg" == "--host" ]]; then
    j=\$((i+1))
    sock="\${!j}"
    break
  fi
done
echo "\$*" > "$TEST_DIR/invoked_args.txt"
exec node "$MOCK_SERVER" --socket "\$sock" --log "$TEST_DIR/srv_reqs.jsonl"
EOF
  chmod +x "$FAKE_BIN"
  export LLM_SERVER_BIN="$FAKE_BIN"
  export LLM_MEMINFO_PATH="$OK_MEM"

  START_OUT="$("$ZEROG_BIN" ai daemon start 2>&1)"
  assert_ok "echo \"\$START_OUT\" | grep -qiE 'RUNNING|запущен|started' && [ -S '$LLM_SOCK_PATH' ]" "0g ai daemon start launches daemon cleanly via supervisor on UDS"

  ST_JSON="$("$ZEROG_BIN" ai daemon status --json 2>&1)"
  assert_ok "qjs -e 'const d=JSON.parse(scriptArgs[0]); if(d.status!==\"RUNNING\"||!d.socket||d.preset!==\"fast-1b\") throw 1;' \"\$ST_JSON\"" "0g ai daemon status --json outputs RUNNING telemetry"

  SLOTS_OUT="$("$ZEROG_BIN" ai daemon slots 2>&1)"
  assert_ok "echo \"\$SLOTS_OUT\" | grep -q '\"n_ctx\":3072'" "0g ai daemon slots queries /slots over Unix socket"

  # Create synthetic slot0_key marker to verify daemon stop/start clears stale RAM slot markers
  printf 'zerog\n' > "$LLM_RUNTIME_DIR/slot0_key"

  # Eco mode shuts down resident daemon & cleans socket + stale slot markers
  ECO_OUT="$("$ZEROG_BIN" system eco 2>&1)"
  assert_ok "echo \"\$ECO_OUT\" | grep -q 'ECO MODE' && [ ! -S '$LLM_SOCK_PATH' ] && [ ! -e '$LLM_RUNTIME_DIR/slot0_key' ]" "0g system eco stops resident LLM daemon and removes UDS socket + slot0_key"

  AFTER_JSON="$("$ZEROG_BIN" ai daemon status --json 2>&1)"
  assert_ok "qjs -e 'const d=JSON.parse(scriptArgs[0]); if(d.status!==\"STOPPED\") throw 1;' \"\$AFTER_JSON\"" "Daemon status transitions cleanly to STOPPED after eco"
fi

echo "------------------------------------------------------------"
echo "Phase 1 Daemon TDD Results: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"
[ "$FAIL" -eq 0 ] || exit 1
