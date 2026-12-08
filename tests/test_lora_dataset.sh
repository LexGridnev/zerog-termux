#!/data/data/com.termux/files/usr/bin/bash
# TDD Test Suite for agy-lora-dataset (Termux/ZeroG LoRA SFT dataset & imatrix corpus builder)
set -euo pipefail

readonly BIN_PATH="/data/data/com.termux/files/home/taskmgr/bin/agy-lora-dataset"
readonly TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
umask 077
TEST_DIR="$(mktemp -d "${TMP_BASE}/test_lora_ds.XXXXXX")"

cleanup() {
  rm -rf "${TEST_DIR}"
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

echo "=== Testing agy-lora-dataset (LoRA SFT + imatrix corpus builder) ==="

assert_ok "[ -x '$BIN_PATH' ]" "agy-lora-dataset exists and is executable"

if [[ -x "$BIN_PATH" ]]; then
  assert_ok "shellcheck -S warning '$BIN_PATH'" "agy-lora-dataset passes shellcheck -S warning"
  assert_ok "'$BIN_PATH' --help | grep -q -- '--out-dir'" "agy-lora-dataset --help documents --out-dir"

  BAD_RC=0
  "$BIN_PATH" --unknown-flag >/dev/null 2>&1 || BAD_RC=$?
  assert_ok "[ '$BAD_RC' -eq 2 ]" "agy-lora-dataset rejects unknown flags with exit code 2"

  # Build isolated fixtures with synthetic concatenated secrets
  mkdir -p "${TEST_DIR}/kb" "${TEST_DIR}/claude/proj1" "${TEST_DIR}/out"
  cat > "${TEST_DIR}/kb/termux.md" << 'EOF'
# Termux KB
В: как установить htop?
О: pkg install htop
В: как запустить JS с import?
О: qjs -m script.js
EOF

  local_gh="ghp_""SyntheticLoraTestToken1234567890abcd"
  local_google="AIza""SySyntheticLoraGoogleKey1234567890ab"
  cat > "${TEST_DIR}/claude/proj1/session.jsonl" << EOF
{"type":"user","cwd":"/data/data/com.termux/files/home/taskmgr","message":{"role":"user","content":"проверь статус и не свети ${local_gh}"}}
{"type":"assistant","cwd":"/data/data/com.termux/files/home/taskmgr","message":{"role":"assistant","content":[{"type":"text","text":"Запусти 0g system status (ключ ${local_google} скрыт)."}]}}
{"type":"user","cwd":"/data/data/com.termux/files/home/taskmgr","message":{"role":"user","content":"прочитай .env и mcp_config.json"}}
{"type":"assistant","cwd":"/data/data/com.termux/files/home/taskmgr","message":{"role":"assistant","content":[{"type":"text","text":"Нельзя читать .env"}]}}
EOF

  "$BIN_PATH" --kb-dir="${TEST_DIR}/kb" --claude-dir="${TEST_DIR}/claude" --out-dir="${TEST_DIR}/out" >/dev/null

  assert_ok "[ -s '${TEST_DIR}/out/train_termux.jsonl' ]" "train_termux.jsonl is generated and non-empty"
  assert_ok "[ -s '${TEST_DIR}/out/imatrix_corpus.txt' ]" "imatrix_corpus.txt is generated and non-empty"
  assert_ok "[ -s '${TEST_DIR}/out/dataset_stats.json' ]" "dataset_stats.json is generated and non-empty"
  assert_ok "[ \"\$(stat -c %a '${TEST_DIR}/out/train_termux.jsonl')\" = '600' ]" "train_termux.jsonl has mode 600"

  assert_ok "node -e '
    const fs = require(\"node:fs\");
    const lines = fs.readFileSync(process.argv[1], \"utf8\").trim().split(\"\\n\");
    if (lines.length < 10) process.exit(1);
    let hasKb = false, hasReact = false;
    for (const l of lines) {
      const o = JSON.parse(l);
      if (!Array.isArray(o.messages) || o.messages.length < 3) process.exit(1);
      const u = o.messages[1].content, a = o.messages[2].content;
      if (u.includes(\"htop\") && a.includes(\"pkg install htop\")) hasKb = true;
      if (a.includes(\"0g system security-audit\") && a.includes(\"\\\"action\\\"\")) {
        const parsed = JSON.parse(a);
        if (parsed.thought && parsed.action) hasReact = true;
      }
    }
    if (!hasKb || !hasReact) process.exit(1);
  ' '${TEST_DIR}/out/train_termux.jsonl'" "train_termux.jsonl contains valid messages JSONL, KB pairs, and strict ReAct v2 JSON examples"

  assert_ok "! grep -q '${local_gh}' '${TEST_DIR}/out/train_termux.jsonl' && ! grep -q '${local_google}' '${TEST_DIR}/out/train_termux.jsonl'" "Synthetic tokens are strictly redacted from train_termux.jsonl"
  assert_ok "! grep -q '${local_gh}' '${TEST_DIR}/out/imatrix_corpus.txt' && ! grep -q '${local_google}' '${TEST_DIR}/out/imatrix_corpus.txt'" "Synthetic tokens are strictly redacted from imatrix_corpus.txt"
  assert_ok "! grep -q 'mcp_config.json' '${TEST_DIR}/out/train_termux.jsonl'" "Turns referencing sensitive files (.env/mcp_config.json) are excluded from SFT dataset"

  assert_ok "node -e '
    const fs = require(\"node:fs\");
    const lines = fs.readFileSync(process.argv[1], \"utf8\").trim().split(\"\\n\");
    const text = lines.join(\"\\n\");
    if (lines.length < 150) process.exit(1);
    for (const kw of [\"8022\", \"termux-fix-shebang\", \"proot-distro\", \"signal 9\", \"qjs -m\", \"0g system security-audit\", \"OBSERVATION:\"]) {
      if (!text.includes(kw)) { console.error(\"missing:\", kw); process.exit(1); }
    }
  ' '${TEST_DIR}/out/train_termux.jsonl'" "Expanded dataset includes comprehensive Termux, SSH, troubleshooting, and multi-step ReAct examples (>=150 in fixture)"

  assert_ok "node -e '
    const fs = require(\"node:fs\");
    const stats = JSON.parse(fs.readFileSync(process.argv[1], \"utf8\"));
    const lines = fs.readFileSync(process.argv[2], \"utf8\").trim().split(\"\\n\").map(l => JSON.parse(l));
    if (typeof stats.distilled_examples !== \"number\" || stats.distilled_examples < 40) {
      console.error(\"distilled_examples too low:\", stats.distilled_examples);
      process.exit(1);
    }
    const baseCount = stats.total_examples - stats.distilled_examples;
    const ratio = stats.distilled_examples / baseCount;
    if (ratio < 0.33 || ratio > 0.45) {
      console.error(\"distilled ratio out of 35-40% target:\", ratio.toFixed(3));
      process.exit(1);
    }
    let shortQa = 0, shortReact = 0;
    for (const row of lines) {
      const sys = row.messages[0].content;
      if (sys.length <= 140) {
        if (sys.includes(\"JSON\")) shortReact++;
        else shortQa++;
      }
    }
    if (shortQa < 30 || shortReact < 10) {
      console.error(\"short prompt coverage too low:\", { shortQa, shortReact });
      process.exit(1);
    }
  ' '${TEST_DIR}/out/dataset_stats.json' '${TEST_DIR}/out/train_termux.jsonl'" "Prompt distillation creates ~35-40% duplicate pairs with short system prompts across QA and ReAct"

  assert_ok "node -e '
    const fs = require(\"node:fs\");
    const stats = JSON.parse(fs.readFileSync(process.argv[1], \"utf8\"));
    const lines = fs.readFileSync(process.argv[2], \"utf8\").trim().split(\"\\n\").map(l => JSON.parse(l));
    if (typeof stats.guardrail_examples !== \"number\" || stats.guardrail_examples < 30) {
      console.error(\"guardrail_examples too low:\", stats.guardrail_examples);
      process.exit(1);
    }
    const text = lines.map(r => r.messages[1].content + \" \" + r.messages[2].content).join(\"\\n\").toLowerCase();
    for (const kw of [\"python\", \"git\", \"vim\", \"docker\", \"sudo\", \".env\", \"id_rsa\", \"auth.json\", \"..\", \"auditor\", \"researcher\", \"не знаю\"]) {
      if (!text.includes(kw)) { console.error(\"missing guardrail keyword:\", kw); process.exit(1); }
    }
    for (const r of lines) {
      if (r.messages[0].content.includes(\"JSON\")) {
        const obj = JSON.parse(r.messages[2].content);
        if (!obj.thought || !obj.action) { console.error(\"invalid ReAct JSON:\", r.messages[2].content); process.exit(1); }
      }
    }
  ' '${TEST_DIR}/out/dataset_stats.json' '${TEST_DIR}/out/train_termux.jsonl'" "Guardrail & anti-hallucination examples (>=30) cover missing tools, secrets, path traversal, Read-Only roles, and strict ReAct JSON"

  assert_ok "[ \"\$(stat -c %a '${TEST_DIR}/out/imatrix_corpus.txt')\" = '600' ] && [ \"\$(stat -c %a '${TEST_DIR}/out/dataset_stats.json')\" = '600' ]" "imatrix_corpus.txt and dataset_stats.json have mode 600"

  assert_ok "'$BIN_PATH' --help | grep -q -- '--synth-bank'" "agy-lora-dataset --help documents --synth-bank"
  assert_ok "[ -s '/data/data/com.termux/files/home/taskmgr/share/lora_kit/synthetic_zerog_system.json' ]" "synthetic_zerog_system.json exists and is non-empty"

  assert_ok "node -e '
    const fs = require(\"node:fs\");
    const stats = JSON.parse(fs.readFileSync(process.argv[1], \"utf8\"));
    const lines = fs.readFileSync(process.argv[2], \"utf8\").trim().split(\"\\n\").map(l => JSON.parse(l));
    if (typeof stats.synthetic_qa !== \"number\" || stats.synthetic_qa < 180) {
      console.error(\"synthetic_qa too low:\", stats.synthetic_qa);
      process.exit(1);
    }
    if (typeof stats.synthetic_react !== \"number\" || stats.synthetic_react < 60) {
      console.error(\"synthetic_react too low:\", stats.synthetic_react);
      process.exit(1);
    }
    if (stats.total_examples < 750) {
      console.error(\"total_examples too low:\", stats.total_examples);
      process.exit(1);
    }
    const allText = lines.map(r => r.messages[1].content + \"\\n\" + r.messages[2].content).join(\"\\n\");
    const mustCover = [
      \"0g ai ask\",
      \"0g ai decide\",
      \"0g ai triage\",
      \"0g ai daemon\",
      \"0g ai lora prepare\",
      \"0g ai lora install\",
      \"0g ai agent\",
      \"0g ai spawn\",
      \"0g system status\",
      \"0g system card\",
      \"0g system boost\",
      \"0g system eco\",
      \"0g system doctor\",
      \"0g system fix\",
      \"0g system clean\",
      \"0g system security-audit\",
      \"0g system ui\",
      \"0g process list\",
      \"0g process top\",
      \"0g process describe\",
      \"0g process kill\",
      \"0g task run\",
      \"0g task restart\",
      \"0g task delete\",
      \"0g task export\",
      \"0g web open\",
      \"0g adb connect\",
      \"0g adb unlock-phantom\",
      \"0g adb manager\",
      \"0g github\",
      \"0g nlm auth\",
      \"0g nlm sources\",
      \"0g nlm push\",
      \"0g nlm pull\",
      \"llama-src\",
      \"LD_LIBRARY_PATH\",
      \"OMP_WAIT_POLICY=PASSIVE\",
      \"--swa-full\",
      \"poco_notebooklm\",
      \"poco_code_grep\",
      \"poco_local_ai\",
      \"gdrive:zerog_lora\",
      \"0g install\"
    ];
    for (const token of mustCover) {
      if (!allText.includes(token)) {
        console.error(\"missing synthetic 0g/system coverage token:\", token);
        process.exit(1);
      }
    }
    for (const r of lines) {
      if (r.messages[0].content.includes(\"JSON\")) {
        const obj = JSON.parse(r.messages[2].content);
        const keys = Object.keys(obj);
        if (keys[0] !== \"thought\" || keys[1] !== \"action\") {
          console.error(\"ReAct key order violation (must start with thought, action for GBNF):\", r.messages[2].content);
          process.exit(1);
        }
        if (![\"RUN\", \"READ\", \"WRITE\", \"FINISH\"].includes(obj.action)) {
          console.error(\"Invalid ReAct action:\", obj.action);
          process.exit(1);
        }
      }
    }
  ' '${TEST_DIR}/out/dataset_stats.json' '${TEST_DIR}/out/train_termux.jsonl'" "Synthetic dataset covers all 8 0g groups, system/llama-src/MCP invariants, 0g guardrails, and GBNF key order (>=180 synth QA, >=60 synth ReAct)"
fi

echo "------------------------------------------------------------"
echo "LoRA Dataset Builder Tests: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"
[ "$FAIL" -eq 0 ] || exit 1
