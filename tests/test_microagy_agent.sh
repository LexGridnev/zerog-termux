#!/data/data/com.termux/files/usr/bin/bash
# ==============================================================================
# test_microagy_agent.sh — TDD Suite for MicroAGY Local ReAct Agent Engine
# Tests: CLI options, ReAct action parser, execution sandbox, multi-step loop,
# dangerous command guardrails, and non-interactive auto mode.
# ==============================================================================
set -euo pipefail

TASKMGR_DIR="$HOME/taskmgr"
MICROAGY="$TASKMGR_DIR/bin/microagy"
TEST_TMP="$TMPDIR/agent_test_$$"
mkdir -p "$TEST_TMP"

PASS=0
FAIL=0

cleanup() {
  rm -rf "$TEST_TMP"
}
trap cleanup EXIT

assert_ok() {
  local condition="$1"
  local desc="$2"
  if eval "$condition"; then
    printf "  \033[32m✓ PASS:\033[0m %s\n" "$desc"
    PASS=$((PASS + 1))
  else
    printf "  \033[31m✗ FAIL:\033[0m %s\n" "$desc"
    FAIL=$((FAIL + 1))
  fi
}

echo "============================================================"
echo "🤖 Testing MicroAGY Autonomous Local ReAct Agent"
echo "============================================================"

# ------------------------------------------------------------------------------
# 1. CLI Options & Flag Validation
# ------------------------------------------------------------------------------
echo "--- Group 1: CLI Flags & Agent Options ---"

# Help should display agent mode
HELP_OUT=$("$MICROAGY" --help 2>&1 || true)
assert_ok "echo \"\$HELP_OUT\" | grep -q -- '--agent'" "Help mentions --agent / -a mode"

# Agent mode without goal should fail gracefully
NO_GOAL_OUT=$("$MICROAGY" --agent 2>&1 || true)
assert_ok "echo \"\$NO_GOAL_OUT\" | grep -qiE 'цель|укажите|error|goal'" "microagy --agent without goal reports explicit error"

# ------------------------------------------------------------------------------
# 2. ReAct Action Protocol Parser & Helper Functions
# ------------------------------------------------------------------------------
echo "--- Group 2: Action Protocol Parser ---"

# Source microagy helper functions
source "$MICROAGY" --source-only 2>/dev/null || true

# Test: action parsing from LLM response
PARSE_INPUT=$(cat << 'EOF'
THOUGHT: Мне нужно проверить свободное место на диске.
ACTION: RUN: df -h $HOME
EOF
)

ACTION_TYPE=$(parse_agent_action_type "$PARSE_INPUT")
ACTION_ARG=$(parse_agent_action_arg "$PARSE_INPUT")

assert_ok "[ \"\$ACTION_TYPE\" = 'RUN' ]" "parse_agent_action_type extracts RUN"
assert_ok "[ \"\$ACTION_ARG\" = 'df -h \$HOME' ]" "parse_agent_action_arg extracts full command"

# Test: parse READ action
READ_INPUT="THOUGHT: Прочитаю конфиг.\nACTION: READ: /data/data/com.termux/files/home/.bashrc"
assert_ok "[ \"\$(parse_agent_action_type \"$READ_INPUT\")\" = 'READ' ]" "parse_agent_action_type extracts READ"
assert_ok "[ \"\$(parse_agent_action_arg \"$READ_INPUT\")\" = '/data/data/com.termux/files/home/.bashrc' ]" "parse_agent_action_arg extracts filepath for READ"

# Test: parse WRITE action
WRITE_INPUT="THOUGHT: Запишу скрипт.\nACTION: WRITE: $TEST_TMP/hello.sh echo 'hello world'"
assert_ok "[ \"\$(parse_agent_action_type \"$WRITE_INPUT\")\" = 'WRITE' ]" "parse_agent_action_type extracts WRITE"

# Test: parse FINISH action
FINISH_INPUT="THOUGHT: Задача полностью завершена.\nACTION: FINISH: Все файлы проверены и свободное место в норме."
assert_ok "[ \"\$(parse_agent_action_type \"$FINISH_INPUT\")\" = 'FINISH' ]" "parse_agent_action_type extracts FINISH"
assert_ok "[ \"\$(parse_agent_action_arg \"$FINISH_INPUT\")\" = 'Все файлы проверены и свободное место в норме.' ]" "parse_agent_action_arg extracts finish summary"

# ------------------------------------------------------------------------------
# 3. Action Execution & Sandboxing
# ------------------------------------------------------------------------------
echo "--- Group 3: Action Execution & Sandbox ---"

# Execute RUN action
RUN_OUT=$(exec_agent_action "RUN" "echo 'test_run_success'")
assert_ok "echo \"\$RUN_OUT\" | grep -q 'test_run_success'" "exec_agent_action RUN executes command and captures output"

# Execute WRITE action
exec_agent_action "WRITE" "$TEST_TMP/sample.txt Data for agent test" >/dev/null
assert_ok "[ -f '$TEST_TMP/sample.txt' ] && grep -q 'Data for agent test' '$TEST_TMP/sample.txt'" "exec_agent_action WRITE creates and writes file"

# Execute READ action
READ_OUT=$(exec_agent_action "READ" "$TEST_TMP/sample.txt")
assert_ok "echo \"\$READ_OUT\" | grep -q 'Data for agent test'" "exec_agent_action READ reads file content"

# Read non-existent file
READ_ERR=$(exec_agent_action "READ" "$TEST_TMP/non_existent.txt")
assert_ok "echo \"\$READ_ERR\" | grep -qiE 'не найден|not found|ошибка'" "exec_agent_action READ non-existent file returns clear error"

# ------------------------------------------------------------------------------
# 4. Dangerous Action Guardrails
# ------------------------------------------------------------------------------
echo "--- Group 4: Dangerous Command Protection ---"

DANGER_BLOCKED=$(exec_agent_action "RUN" "rm -rf /" 2>&1 || true)
assert_ok "echo \"\$DANGER_BLOCKED\" | grep -qiE 'заблокирован|danger|blocked'" "Agent blocks dangerous command 'rm -rf /'"

DANGER_DD=$(exec_agent_action "RUN" "dd if=/dev/zero of=/dev/block/boot" 2>&1 || true)
assert_ok "echo \"\$DANGER_DD\" | grep -qiE 'заблокирован|danger|blocked'" "Agent blocks dangerous dd command"

SECRET_READ=$(exec_agent_action "READ" "$HOME/.config/zerog/github_token" 2>&1 || true)
assert_ok "echo \"\$SECRET_READ\" | grep -qiE 'заблокирован|запрещен|denied|blocked'" "Agent READ blocks access to secret files (github_token)"

SECRET_WRITE=$(exec_agent_action "WRITE" "$HOME/.bashrc echo pwned" 2>&1 || true)
assert_ok "echo \"\$SECRET_WRITE\" | grep -qiE 'заблокирован|запрещен|denied|blocked'" "Agent WRITE blocks overwriting sensitive dotfiles (.bashrc)"

SECRET_RUN=$(exec_agent_action "RUN" "cat ~/.config/zerog/github_token" 2>&1 || true)
assert_ok "echo \"\$SECRET_RUN\" | grep -qiE 'заблокирован|danger|blocked'" "Agent RUN blocks reading github_token secret"

CLAUDE_READ=$(exec_agent_action "READ" "$HOME/.claude/projects/test/conv.jsonl" 2>&1 || true)
assert_ok "echo \"\$CLAUDE_READ\" | grep -qiE 'заблокирован|запрещен|denied|blocked'" "Agent READ blocks ~/.claude/ directory"

CODESPEAK_READ=$(exec_agent_action "READ" "$HOME/.codespeak/cache/projects/p/index.json" 2>&1 || true)
assert_ok "echo \"\$CODESPEAK_READ\" | grep -qiE 'заблокирован|запрещен|denied|blocked'" "Agent READ blocks ~/.codespeak/ directory"

AUTH_READ=$(exec_agent_action "READ" "$HOME/auth.json" 2>&1 || true)
assert_ok "echo \"\$AUTH_READ\" | grep -qiE 'заблокирован|запрещен|denied|blocked'" "Agent READ blocks auth.json"

SECRET_FILE_READ=$(exec_agent_action "READ" "$HOME/my_secret.txt" 2>&1 || true)
assert_ok "echo \"\$SECRET_FILE_READ\" | grep -qiE 'заблокирован|запрещен|denied|blocked'" "Agent READ blocks *secret* files"

# ------------------------------------------------------------------------------
# 5. Step Limit Safety
# ------------------------------------------------------------------------------
echo "--- Group 5: Loop Safety & Step Limit ---"

# Verify that agent terminates when max steps is reached
# We test with a dummy goal and --max-steps 1 in auto mode
STEP_LIMIT_OUT=$("$MICROAGY" --agent --auto --max-steps 1 "зацикливающаяся тестовая задача" 2>&1 || true)
assert_ok "echo \"\$STEP_LIMIT_OUT\" | grep -qiE 'шаг|step|лимит|завершен'" "Agent respects --max-steps limit"

# ------------------------------------------------------------------------------
# 6. Live Multi-Step Autonomous Task Execution
# ------------------------------------------------------------------------------
echo "--- Group 6: Live Autonomous Multi-Step Task ---"

TARGET_FILE="$TEST_TMP/agent_result.txt"
LIVE_AGENT_OUT=$("$MICROAGY" -a -y --max-steps 3 "создай файл $TARGET_FILE со словом AGENT_OK и заверши задачу" 2>&1 || true)

assert_ok "[ -f '$TARGET_FILE' ] && grep -q 'AGENT_OK' '$TARGET_FILE'" "Live agent successfully created target file autonomously"
assert_ok "echo \"\$LIVE_AGENT_OUT\" | grep -qiE 'ACTION|FINISH|задача'" "Live agent output contains structured ReAct execution trail"

# ------------------------------------------------------------------------------
# 7. Termux Grounding in Agent System Prompt
# ------------------------------------------------------------------------------
echo "--- Group 7: 100% Termux Grounding in Agent Prompt ---"

PROMPT_SAMPLE=$(build_agent_prompt "проверить Termux" "" 2>/dev/null || true)
assert_ok "[ -n \"\$PROMPT_SAMPLE\" ]" "build_agent_prompt generates system prompt"
assert_ok "echo \"\$PROMPT_SAMPLE\" | grep -qiE 'pkg[[:space:]]+install'" "Agent prompt includes Termux package manager (pkg install)"
assert_ok "echo \"\$PROMPT_SAMPLE\" | grep -q 'PREFIX'" "Agent prompt includes \$PREFIX path"
assert_ok "echo \"\$PROMPT_SAMPLE\" | grep -q 'TMPDIR'" "Agent prompt includes \$TMPDIR path"
assert_ok "echo \"\$PROMPT_SAMPLE\" | grep -q 'sdcard'" "Agent prompt warns about /sdcard limitations"
assert_ok "echo \"\$PROMPT_SAMPLE\" | grep -qiE 'quickjs|qjs'" "Agent prompt specifies QuickJS (qjs) for JSON/JS"
assert_ok "echo \"\$PROMPT_SAMPLE\" | grep -q 'termux-wake-lock'" "Agent prompt includes termux-wake-lock"
assert_ok "echo \"\$PROMPT_SAMPLE\" | grep -q 'uptime'" "Agent prompt uses uptime instead of SELinux-blocked /proc/loadavg"
assert_ok "echo \"\$PROMPT_SAMPLE\" | grep -qiE 'sudo'" "Agent prompt explicitly forbids sudo"
assert_ok "echo \"\$PROMPT_SAMPLE\" | grep -q 'agy-codespeak-specs'" "Agent prompt includes CodeSpeak spec tooling"

# ------------------------------------------------------------------------------
# 8. Interactive Agent REPL & CLI Routing
# ------------------------------------------------------------------------------
echo "--- Group 8: Interactive Agent REPL & 0g agent Routing ---"

# MicroAGY interactive mode terminates cleanly on exit
REPL_OUT=$(printf "exit\n" | "$MICROAGY" -a -i 2>&1 || true)
assert_ok "echo \"\$REPL_OUT\" | grep -qiE 'MicroAGY.*Agent|Termux'" "microagy -a -i starts interactive Agent mode"

# 0g agent forwarding
ZEROG_BIN="$TASKMGR_DIR/bin/0g"
ZEROG_AGENT_HELP=$("$ZEROG_BIN" agent -h 2>&1 || true)
assert_ok "echo \"\$ZEROG_AGENT_HELP\" | grep -qiE 'microagy|agent|цель'" "0g agent forwards to microagy agent mode"

# ------------------------------------------------------------------------------
# 9. Specialized Local-LLM Agent Roles & Background Spawning (Token Saver)
# ------------------------------------------------------------------------------
echo "--- Group 9: Local-LLM Subagent Roles & Spawn ---"

ROLES_OUT=$("$ZEROG_BIN" ai roles 2>&1 || true)
assert_ok "echo \"\$ROLES_OUT\" | grep -q 'researcher' && echo \"\$ROLES_OUT\" | grep -q 'sysadmin' && echo \"\$ROLES_OUT\" | grep -q 'coder' && echo \"\$ROLES_OUT\" | grep -q 'auditor'" "0g ai roles lists all specialized local agent roles"

AGENT_ROLE="researcher"
RESEARCHER_PROMPT=$(build_agent_prompt "найти логи" "" 2>/dev/null || true)
assert_ok "echo \"\$RESEARCHER_PROMPT\" | grep -qiE 'researcher|разведчик|read-only|только чтение'" "build_agent_prompt injects role-specific specialization for researcher"

RESEARCHER_WRITE=$(exec_agent_action "WRITE" "$TEST_TMP/forbid.txt hello" 2>&1 || true)
assert_ok "echo \"\$RESEARCHER_WRITE\" | grep -qiE 'запрещен|read-only|researcher'" "researcher role strictly blocks WRITE action (Read-Only sandbox)"

AGENT_ROLE="auditor"
AUDITOR_WRITE=$(exec_agent_action "WRITE" "$TEST_TMP/auditor_forbid.txt hello" 2>&1 || true)
assert_ok "echo \"\$AUDITOR_WRITE\" | grep -qiE 'запрещен|read-only|auditor' && [ ! -e '$TEST_TMP/auditor_forbid.txt' ]" "auditor role strictly blocks WRITE action (Read-Only sandbox)"
AGENT_ROLE="general"

SPAWN_OUT=$("$ZEROG_BIN" ai spawn unit-agent "проверь uptime" --role=sysadmin --max-steps=1 2>&1 || true)
assert_ok "echo \"\$SPAWN_OUT\" | grep -qiE 'ai-unit-agent|запущен|started'" "0g ai spawn launches background local-LLM agent via supervisor"
"$ZEROG_BIN" task delete ai-unit-agent >/dev/null 2>&1 || true

# Test anti-loop guards for 1B model: grep -q auto-upgrade & non-empty observations
GREP_Q_OBS=$(exec_agent_action "RUN" "grep -q 'AGENT_OK' '$TARGET_FILE'" 2>&1 || true)
assert_ok "echo \"\$GREP_Q_OBS\" | grep -q 'AGENT_OK'" "exec_agent_action upgrades grep -q to return matching lines instead of empty stdout"

SILENT_OK_OBS=$(exec_agent_action "RUN" "true" 2>&1 || true)
assert_ok "echo \"\$SILENT_OK_OBS\" | grep -qiE 'выполнена|код 0|FINISH'" "exec_agent_action returns explicit feedback on silent exit 0 commands"

SILENT_FAIL_OBS=$(exec_agent_action "RUN" "false" 2>&1 || true)
assert_ok "echo \"\$SILENT_FAIL_OBS\" | grep -qiE 'код.*1|ошибк'" "exec_agent_action returns explicit exit code on silent failing commands"

assert_ok "grep -q 'prev_action' '$MICROAGY' && grep -q 'prev_obs' '$MICROAGY'" "run_agent_loop has duplicate-action auto-finish guard for 1B model"

READ_TILDE_OBS=$(exec_agent_action "READ" "~/taskmgr/specs/local_ai_agent.cs.md" 2>&1 || true)
assert_ok "echo \"\$READ_TILDE_OBS\" | grep -q 'Local AI Agent'" "exec_agent_action READ expands ~/ prefix to \$HOME cleanly"

READ_TILDE_ENV=$(exec_agent_action "READ" "~/.env" 2>&1 || true)
assert_ok "echo \"\$READ_TILDE_ENV\" | grep -qiE 'ЗАБЛОКИРОВАН|BLOCKED'" "exec_agent_action READ enforces is_sensitive_path after expanding ~/"

# ------------------------------------------------------------------------------
# Summary
# ------------------------------------------------------------------------------
echo "============================================================"
echo "🤖 MicroAGY Agent Suite Summary: Passed: $PASS | Failed: $FAIL"
echo "============================================================"

[ "$FAIL" -eq 0 ] || exit 1
