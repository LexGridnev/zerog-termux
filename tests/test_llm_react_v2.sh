#!/data/data/com.termux/files/usr/bin/bash
# TDD Phase 3: GBNF/JSON-Schema Constrained ReAct Loop, Glob Guard, Multiline WRITE & Read-Only Sandbox
set -euo pipefail

TASKMGR_DIR="$HOME/taskmgr"
SCHEMA_FILE="$TASKMGR_DIR/share/microagy_schemas/react_action.schema.json"
GBNF_FILE="$TASKMGR_DIR/share/microagy_grammars/react_action.gbnf"
RO_GBNF_FILE="$TASKMGR_DIR/share/microagy_grammars/react_action_readonly.gbnf"
MICROAGY="$TASKMGR_DIR/bin/microagy"
MOCK_SERVER="$TASKMGR_DIR/tests/helpers/mock_llama_server.js"
TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
umask 077
TEST_DIR="$(mktemp -d "$TMP_BASE/test_llm_react.XXXXXX")"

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

echo "=== Phase 3 TDD: Constrained ReAct, Glob Rejector & Tool Sandbox ==="

assert_ok "[ -s '$SCHEMA_FILE' ]" "react_action.schema.json exists"
assert_ok "[ -s '$GBNF_FILE' ]" "react_action.gbnf exists"

if [[ -s "$SCHEMA_FILE" ]] && [[ -s "$GBNF_FILE" ]]; then
  assert_ok "qjs -e 'const s=JSON.parse(scriptArgs[0]); if(!s.properties?.thought||!s.properties?.action||!Array.isArray(s.oneOf)) throw 1;' \"\$(cat '$SCHEMA_FILE')\"" "react_action.schema.json validates required schema contract"
  assert_ok "grep -q 'runact' '$GBNF_FILE' && grep -q 'writeact' '$GBNF_FILE' && grep -q 'readact' '$GBNF_FILE' && grep -q 'finishact' '$GBNF_FILE'" "react_action.gbnf defines RUN/READ/WRITE/FINISH productions with thought-first ordering"

  # Source microagy functions
  # shellcheck disable=SC1090
  source "$MICROAGY" --source-only 2>/dev/null || true

  # Prefix-cache invariant: static format instructions come BEFORE dynamic goal and append-only history
  V2_PROMPT_SAMPLE="$(build_agent_prompt_json "GOAL_MARKER" "HIST_MARKER")"
  assert_ok "qjs -e 'const p=scriptArgs[0]; const fmt=p.indexOf(\"Формат ответа\"), g=p.indexOf(\"GOAL_MARKER\"), h=p.indexOf(\"HIST_MARKER\"); if(fmt<0||g<0||h<0||!(fmt<g && g<h)) throw 1;' \"\$V2_PROMPT_SAMPLE\"" "build_agent_prompt_json orders static prefix before goal and append-only history"

  # 1. Pre-exec Read-Only guard blocking mutating shell redirections for researcher/auditor
  AGENT_ROLE="researcher"
  RO_REDIR="$(exec_agent_action "RUN" "echo hacked > $TEST_DIR/pwn.txt" 2>&1 || true)"
  assert_ok "echo \"\$RO_REDIR\" | grep -qiE 'запрещен|read-only|блокирован' && [ ! -e '$TEST_DIR/pwn.txt' ]" "researcher blocks mutating shell redirection (>)"

  AGENT_ROLE="auditor"
  RO_RM="$(exec_agent_action "RUN" "rm -f $TEST_DIR/somefile" 2>&1 || true)"
  assert_ok "echo \"\$RO_RM\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks mutating shell file operations (rm)"
  RO_NODE="$(exec_agent_action "RUN" "node -e 'console.log(1)'" 2>&1 || true)"
  assert_ok "echo \"\$RO_NODE\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks inline script execution (node -e)"
  RO_QJS="$(exec_agent_action "RUN" "qjs -e 'console.log(1)'" 2>&1 || true)"
  assert_ok "echo \"\$RO_QJS\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks inline QuickJS execution (qjs -e)"
  RO_CURL="$(exec_agent_action "RUN" "curl -o $TEST_DIR/dl.txt http://127.0.0.1:8080/" 2>&1 || true)"
  assert_ok "echo \"\$RO_CURL\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks curl file write flags (-o)"
  RO_FIND="$(exec_agent_action "RUN" "find $TEST_DIR -exec sh -c 'echo x' {} \;" 2>&1 || true)"
  assert_ok "echo \"\$RO_FIND\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks find -exec"
  RO_TASK="$(exec_agent_action "RUN" "0g task run evil -- echo hi" 2>&1 || true)"
  assert_ok "echo \"\$RO_TASK\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks mutating 0g task run"
  RO_SUBSH="$(exec_agent_action "RUN" "echo \$(rm -f $TEST_DIR/subsh.txt)" 2>&1 || true)"
  assert_ok "echo \"\$RO_SUBSH\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks mutating command substitution \$(rm ...)"
  RO_BTICK="$(exec_agent_action "RUN" "echo \`touch $TEST_DIR/btick.txt\`" 2>&1 || true)"
  assert_ok "echo \"\$RO_BTICK\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks mutating backtick substitution \`touch ...\`"
  AGENT_ROLE="general"

  GREP_WARN="$(cmd_accesses_sensitive_path "ls -la /tmp" 2>&1 >/dev/null || true)"
  assert_ok "[ -z \"\$GREP_WARN\" ]" "cmd_accesses_sensitive_path emits zero grep stderr warnings"

  # 1b. Relative path, symlink, and RUN secret access hardening
  ln -sfn "$HOME/.config/zerog/github_token" "$TEST_DIR/safe_alias.txt"
  REL_ENV_ERR="$(cd "$TEST_DIR" && exec_agent_action "READ" ".env" 2>&1 || true)"
  assert_ok "echo \"\$REL_ENV_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|запрещен|BLOCKED'" "READ blocks relative .env without leading slash"
  REL_BASHRC_ERR="$(cd "$TEST_DIR" && exec_agent_action "READ" ".bashrc" 2>&1 || true)"
  assert_ok "echo \"\$REL_BASHRC_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|запрещен|BLOCKED'" "READ blocks relative .bashrc without leading slash"
  SYM_ERR="$(exec_agent_action "READ" "$TEST_DIR/safe_alias.txt" 2>&1 || true)"
  assert_ok "echo \"\$SYM_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|запрещен|BLOCKED'" "READ resolves symlinks and blocks symlink pointing to secret file"
  RUN_OAUTH_ERR="$(exec_agent_action "RUN" "cat ~/.gemini/antigravity-cli/antigravity-oauth-token" 2>&1 || true)"
  assert_ok "echo \"\$RUN_OAUTH_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|ОПАСНАЯ|BLOCKED'" "RUN blocks reading antigravity-oauth-token"
  RUN_MCP_ERR="$(exec_agent_action "RUN" "cat ~/.gemini/config/mcp_config.json" 2>&1 || true)"
  assert_ok "echo \"\$RUN_MCP_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|ОПАСНАЯ|BLOCKED'" "RUN blocks reading mcp_config.json"
  RUN_HIST_ERR="$(exec_agent_action "RUN" "cat ~/.bash_history" 2>&1 || true)"
  assert_ok "echo \"\$RUN_HIST_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|ОПАСНАЯ|BLOCKED'" "RUN blocks reading .bash_history"
  RUN_ENV_ERR="$(exec_agent_action "RUN" "cat .env" 2>&1 || true)"
  assert_ok "echo \"\$RUN_ENV_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|ОПАСНАЯ|BLOCKED'" "RUN blocks reading relative .env"

  # 2. Wildcard/Glob rejection on READ
  GLOB_ERR="$(exec_agent_action "READ" "/data/data/com.termux/files/usr/bin/llama*" 2>&1 || true)"
  assert_ok "echo \"\$GLOB_ERR\" | grep -qiE 'шаблон|glob|\*|не поддержива|exact'" "READ rejects wildcard globs with corrective instruction"

  # 3. Multiline / JSON structured ReAct execution loop over warm UDS mock with GBNF
  TARGET_JSON="$TEST_DIR/multiline_out.txt"
  SOCK="$LLM_SOCK_PATH"
  LOG="$TEST_DIR/react_reqs.jsonl"
  SCRIPT="$TEST_DIR/react_script.json"
  cat << EOF > "$SCRIPT"
[
  { "content": "{\"thought\":\"Попробуем прочитать маской\",\"action\":\"READ\",\"path\":\"$TEST_DIR/*.sh\"}", "cache_n": 0 },
  { "content": "{\"thought\":\"Запишем многострочный файл\",\"action\":\"WRITE\",\"path\":\"$TARGET_JSON\",\"content\":\"line1\\\\nline2 key=val\"}", "cache_n": 120 },
  { "content": "{\"thought\":\"Все готово\",\"action\":\"FINISH\",\"summary\":\"REACT_V2_OK\"}", "cache_n": 180 }
]
EOF
  mkdir -p "$LLM_RUNTIME_DIR"
  chmod 700 "$LLM_RUNTIME_DIR"
  node "$MOCK_SERVER" --socket "$SOCK" --log "$LOG" --script "$SCRIPT" >"$TEST_DIR/mock.out" 2>&1 &
  MOCK_PID=$!
  for _ in $(seq 1 30); do
    [[ -S "$SOCK" ]] && curl -sf --unix-socket "$SOCK" http://localhost/health >/dev/null 2>&1 && break
    sleep 0.1
  done

  LOOP_OUT="$(LLM_DAEMON=1 "$MICROAGY" agent --auto --max-steps=4 "создай $TARGET_JSON" 2>&1 || true)"
  assert_ok "[ -f '$TARGET_JSON' ] && grep -q 'line1' '$TARGET_JSON' && grep -q 'line2 key=val' '$TARGET_JSON'" "Constrained JSON WRITE preserves newlines and spaces cleanly"
  assert_ok "echo \"\$LOOP_OUT\" | grep -q 'REACT_V2_OK'" "ReAct v2 self-corrects after glob READ error and completes FINISH"
  assert_ok "grep -q '\"has_grammar\":true' '$LOG' && grep -q '\"id_slot\":1' '$LOG'" "ReAct v2 requests attach grammar and pin to id_slot=1"

  # 4. Security hardening: spawn injection/role escalation, RUN secret obfuscation, Read-Only escapes
  local_spawn_pwn="$TEST_DIR/pwn_spawn"
  AGENT_ROLE="auditor"
  AGENT_MAX_STEPS=0
  LLM_DAEMON=0
  export LLM_DAEMON
  spawn_background_agent "inj-test" "check \$(touch $local_spawn_pwn) --role=general" >/dev/null 2>&1 || true
  sleep 0.3
  assert_ok "[ ! -e '$local_spawn_pwn' ]" "spawn_background_agent prevents command injection via \$() in goal"
  assert_ok "grep -q -- '--role=auditor' '$TASKMGR_STATE_DIR/jobs.json' && grep -q -- ' -- ' '$TASKMGR_STATE_DIR/jobs.json'" "spawn_background_agent preserves role and inserts -- before goal"
  "$TASKMGR_DIR/bin/tm" delete ai-inj-test >/dev/null 2>&1 || true

  BAD_SPAWN_RC=0
  (spawn_background_agent "../evil" "echo hi") >/dev/null 2>&1 || BAD_SPAWN_RC=$?
  assert_ok "[ '$BAD_SPAWN_RC' -ne 0 ]" "spawn_background_agent rejects path traversal task names"

  RUN_RCLONE_ERR="$(exec_agent_action "RUN" "cat ~/.config/rclone/rclone.conf" 2>&1 || true)"
  assert_ok "echo \"\$RUN_RCLONE_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|ОПАСНАЯ|BLOCKED'" "RUN blocks reading ~/.config/rclone/rclone.conf"
  RUN_OBF_ERR="$(exec_agent_action "RUN" 'cat ~/.co"nfi"g/zerog/github_token' 2>&1 || true)"
  assert_ok "echo \"\$RUN_OBF_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|ОПАСНАЯ|BLOCKED'" "RUN blocks quote-split obfuscated secret path"
  RUN_TERMUX_ERR="$(exec_agent_action "RUN" "cat ~/.termux/termux.properties" 2>&1 || true)"
  assert_ok "echo \"\$RUN_TERMUX_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|ОПАСНАЯ|BLOCKED'" "RUN blocks reading ~/.termux/"
  RUN_PEM_ERR="$(exec_agent_action "RUN" "cat ~/my.pem" 2>&1 || true)"
  assert_ok "echo \"\$RUN_PEM_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|ОПАСНАЯ|BLOCKED'" "RUN blocks reading .pem keys"
  RUN_SQLITE_ERR="$(exec_agent_action "RUN" "cat ~/data.sqlite" 2>&1 || true)"
  assert_ok "echo \"\$RUN_SQLITE_ERR\" | grep -qiE 'ЗАБЛОКИРОВАН|ОПАСНАЯ|BLOCKED'" "RUN blocks reading .sqlite databases"

  AGENT_ROLE="auditor"
  RO_ANY_SUB="$(exec_agent_action "RUN" "echo \$(id)" 2>&1 || true)"
  assert_ok "echo \"\$RO_ANY_SUB\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks arbitrary \$() command substitution"
  RO_ANY_BT="$(exec_agent_action "RUN" 'echo `id`' 2>&1 || true)"
  assert_ok "echo \"\$RO_ANY_BT\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks arbitrary backtick substitution"
  RO_AWK_SYS="$(exec_agent_action "RUN" "awk 'BEGIN{system(\"id\")}'" 2>&1 || true)"
  assert_ok "echo \"\$RO_AWK_SYS\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks awk system() execution"
  RO_RCLONE="$(exec_agent_action "RUN" "rclone ls gdrive:" 2>&1 || true)"
  assert_ok "echo \"\$RO_RCLONE\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks rclone in Read-Only role"
  RO_ADB="$(exec_agent_action "RUN" "adb shell id" 2>&1 || true)"
  assert_ok "echo \"\$RO_ADB\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks adb in Read-Only role"
  RO_NLM="$(exec_agent_action "RUN" "0g nlm push report.md" 2>&1 || true)"
  assert_ok "echo \"\$RO_NLM\" | grep -qiE 'запрещен|read-only|блокирован'" "auditor blocks 0g nlm in Read-Only role"
  RO_OK_LS="$(exec_agent_action "RUN" "ls -la '$TEST_DIR'" 2>&1 || true)"
  assert_ok "echo \"\$RO_OK_LS\" | grep -q 'meminfo_ok'" "auditor still allows safe ls -la inspection"
  AGENT_ROLE="general"

  # 5. Role-scoped GBNF grammar & zerog-Q4_0 prompt alignment + slot status detection
  assert_ok "[ -s '$RO_GBNF_FILE' ] && grep -q 'runact' '$RO_GBNF_FILE' && grep -q 'readact' '$RO_GBNF_FILE' && grep -q 'finishact' '$RO_GBNF_FILE' && ! grep -q 'writeact' '$RO_GBNF_FILE'" "react_action_readonly.gbnf allows RUN/READ/FINISH and excludes WRITE"
  assert_ok "grep -q 'tstr' '$GBNF_FILE' && grep -q '{1,120}' '$GBNF_FILE' && grep -q 'tstr' '$RO_GBNF_FILE' && grep -q '{1,120}' '$RO_GBNF_FILE'" "Both GBNF grammars bound thought length ({1,120}) to prevent token-limit truncation"

  AGENT_ROLE="auditor"
  AUD_PROMPT_JSON="$(build_agent_prompt_json "запусти 0g system security-audit" "")"
  assert_ok "! printf '%s' \"\$AUD_PROMPT_JSON\" | grep -q '\"action\":\"WRITE\"'" "build_agent_prompt_json omits WRITE action template for Read-Only auditor role"
  assert_ok "[ \"\$(select_agent_grammar_file)\" = '$RO_GBNF_FILE' ]" "select_agent_grammar_file picks readonly GBNF for auditor"

  AGENT_ROLE="researcher"
  assert_ok "[ \"\$(select_agent_grammar_file)\" = '$RO_GBNF_FILE' ]" "select_agent_grammar_file picks readonly GBNF for researcher"

  AGENT_ROLE="general"
  GEN_PROMPT_JSON="$(build_agent_prompt_json "проверь файлы" "")"
  assert_ok "printf '%s' \"\$GEN_PROMPT_JSON\" | grep -q '\"action\":\"WRITE\"' && printf '%s' \"\$GEN_PROMPT_JSON\" | grep -q '\"action\":\"RUN\"'" "build_agent_prompt_json includes both WRITE and RUN templates for general role"
  assert_ok "[ \"\$(select_agent_grammar_file)\" = '$GBNF_FILE' ]" "select_agent_grammar_file picks full GBNF for general role"

  # Duplicate error guard: repeating a blocked/error action must NOT report false Задача выполнена!
  ERR_DUP_SCRIPT="$TEST_DIR/err_dup_script.json"
  cat << 'EOF' > "$ERR_DUP_SCRIPT"
[
  { "content": "{\"thought\":\"Пробуем несуществующую команду\",\"action\":\"RUN\",\"command\":\"nonexistent_cmd_xyz_123\"}", "cache_n": 0 },
  { "content": "{\"thought\":\"Повторяем несуществующую команду\",\"action\":\"RUN\",\"command\":\"nonexistent_cmd_xyz_123\"}", "cache_n": 80 }
]
EOF
  if [[ -n "$MOCK_PID" ]] && kill -0 "$MOCK_PID" 2>/dev/null; then
    kill -TERM "$MOCK_PID" 2>/dev/null || true
    wait "$MOCK_PID" 2>/dev/null || true
  fi
  rm -f "$SOCK" "$LOG"
  node "$MOCK_SERVER" --socket "$SOCK" --log "$LOG" --script "$ERR_DUP_SCRIPT" --slots-dir "$LLM_SLOT_SAVE_DIR" >"$TEST_DIR/mock2.out" 2>&1 &
  MOCK_PID=$!
  for _ in $(seq 1 30); do
    [[ -S "$SOCK" ]] && curl -sf --unix-socket "$SOCK" http://localhost/health >/dev/null 2>&1 && break
    sleep 0.1
  done
  ERR_LOOP_OUT="$(LLM_DAEMON=1 LLM_USE_UDS=1 "$MICROAGY" agent --auto --role=auditor --max-steps=2 "проверь систему" 2>&1 || true)"
  assert_ok "! printf '%s' \"\$ERR_LOOP_OUT\" | grep -q 'Задача выполнена!'" "Repeated blocked action in auditor loop does not report false success"
  assert_ok "grep -q '\"grammar_has_write\":false' '$LOG'" "Auditor /completion grammar payload excludes writeact"
  assert_ok "grep -q 'cmdchar' '$RO_GBNF_FILE'" "Readonly GBNF restricts cmdstr via cmdchar without shell pipes/redirects"

  # Slot-based TRAINED detection in print_status & train_shard via warm UDS daemon
  mkdir -p "$LLM_SLOT_SAVE_DIR"
  TRAIN_OUT="$(LLM_DAEMON=1 LLM_USE_UDS=1 LLM_SLOT_SAVE_DIR="$LLM_SLOT_SAVE_DIR" "$MICROAGY" train adb 2>&1 || true)"
  assert_ok "[ -s '$LLM_SLOT_SAVE_DIR/kb-adb.bin' ] && printf '%s' \"\$TRAIN_OUT\" | grep -q 'adb'" "microagy train compiles kb-adb.bin via warm daemon slot save"
  SLOT_ST_OUT="$(LLM_SLOT_SAVE_DIR="$LLM_SLOT_SAVE_DIR" print_status 2>&1 || true)"
  assert_ok "printf '%s' \"\$SLOT_ST_OUT\" | grep -E 'adb.*TRAINED' >/dev/null" "print_status recognizes v2 kb-<shard>.bin slot snapshot as TRAINED"
fi

echo "------------------------------------------------------------"
echo "Phase 3 Constrained ReAct TDD Results: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"
[ "$FAIL" -eq 0 ] || exit 1
