#!/data/data/com.termux/files/usr/bin/bash
# TDD Test Suite for agy-lora-workflow & `0g ai lora` (LoRA Prepare / Install / Status automation)
set -euo pipefail

readonly BIN_PATH="/data/data/com.termux/files/home/taskmgr/bin/agy-lora-workflow"
readonly ZEROG_BIN="/data/data/com.termux/files/home/taskmgr/bin/0g"
readonly TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
umask 077
TEST_DIR="$(mktemp -d "${TMP_BASE}/test_lora_wf.XXXXXX")"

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

echo "=== Testing agy-lora-workflow & 0g ai lora ==="

assert_ok "[ -x '$BIN_PATH' ]" "agy-lora-workflow exists and is executable"

if [[ -x "$BIN_PATH" ]]; then
  assert_ok "shellcheck -S warning '$BIN_PATH'" "agy-lora-workflow passes shellcheck -S warning"
  assert_ok "'$BIN_PATH' --help | grep -q 'prepare'" "agy-lora-workflow --help documents prepare"
  assert_ok "'$BIN_PATH' --help | grep -q 'install'" "agy-lora-workflow --help documents install"
  assert_ok "'$BIN_PATH' --help | grep -q 'status'" "agy-lora-workflow --help documents status"
  assert_ok "'$ZEROG_BIN' ai lora --help | grep -q 'prepare'" "0g ai lora --help routes to agy-lora-workflow"

  BAD_RC=0
  "$BIN_PATH" unknown-cmd >/dev/null 2>&1 || BAD_RC=$?
  assert_ok "[ '$BAD_RC' -eq 2 ]" "agy-lora-workflow rejects unknown subcommand with exit code 2"

  # 1. Test `prepare` in isolated directories
  mkdir -p "${TEST_DIR}/kb" "${TEST_DIR}/claude" "${TEST_DIR}/kit" "${TEST_DIR}/dl/lora_kit" "${TEST_DIR}/models" "${TEST_DIR}/cfg"
  printf '# Test KB\nВ: как проверить статус?\nО: 0g system status\n' > "${TEST_DIR}/kb/test.md"
  printf '{"nbformat":4,"nbformat_minor":0,"metadata":{},"cells":[]}\n' > "${TEST_DIR}/kit/zerog_train_gemma3.ipynb"

  "$BIN_PATH" prepare \
    --skip-export \
    --kb-dir="${TEST_DIR}/kb" \
    --claude-dir="${TEST_DIR}/claude" \
    --kit-dir="${TEST_DIR}/kit" \
    --download-dir="${TEST_DIR}/dl/lora_kit" >/dev/null

  assert_ok "[ -s '${TEST_DIR}/dl/lora_kit/train_termux.jsonl' ]" "prepare syncs train_termux.jsonl to download-dir"
  assert_ok "[ -s '${TEST_DIR}/dl/lora_kit/imatrix_corpus.txt' ]" "prepare syncs imatrix_corpus.txt to download-dir"
  assert_ok "[ -s '${TEST_DIR}/dl/lora_kit/zerog_train_gemma3.ipynb' ]" "prepare syncs zerog_train_gemma3.ipynb to download-dir"
  assert_ok "[ -s '${TEST_DIR}/kit/dataset_stats.json' ]" "prepare generates dataset_stats.json"

  # 2. Test `install` rejects invalid (non-GGUF) file
  printf 'NOT_A_GGUF_FILE_1234567890' > "${TEST_DIR}/dl/bad.gguf"
  BAD_GGUF_RC=0
  "$BIN_PATH" install \
    --file="${TEST_DIR}/dl/bad.gguf" \
    --models-dir="${TEST_DIR}/models" \
    --models-ini="${TEST_DIR}/cfg/models.ini" \
    --min-size-bytes=8 \
    --no-daemon-stop >/dev/null 2>&1 || BAD_GGUF_RC=$?
  assert_ok "[ '$BAD_GGUF_RC' -ne 0 ]" "install rejects files without valid GGUF magic header"

  # 3. Test `install` auto-discovers valid GGUF in download-dir, installs with 600, updates models.ini
  printf 'GGUF\x03\x00\x00\x00dummy_quantized_weights_payload_ok' > "${TEST_DIR}/dl/gemma-3-1b-it-zerog-Q4_0.gguf"
  "$BIN_PATH" install \
    --download-dir="${TEST_DIR}/dl" \
    --models-dir="${TEST_DIR}/models" \
    --models-ini="${TEST_DIR}/cfg/models.ini" \
    --min-size-bytes=16 \
    --no-daemon-stop >/dev/null

  assert_ok "[ -s '${TEST_DIR}/models/gemma-3-1b-it-zerog-Q4_0.gguf' ]" "install copies GGUF model to models-dir"
  assert_ok "[ \"\$(stat -c %a '${TEST_DIR}/models/gemma-3-1b-it-zerog-Q4_0.gguf')\" = '600' ]" "installed GGUF model has mode 600"
  assert_ok "grep -q '^\[zerog-q4_0\]' '${TEST_DIR}/cfg/models.ini'" "install ensures [zerog-q4_0] preset exists in models.ini"

  # 4. Test `status --format=json`
  # shellcheck disable=SC2034
  STATUS_JSON="$("$BIN_PATH" status \
    --kit-dir="${TEST_DIR}/kit" \
    --download-dir="${TEST_DIR}/dl/lora_kit" \
    --models-dir="${TEST_DIR}/models" \
    --models-ini="${TEST_DIR}/cfg/models.ini" \
    --format=json)"
  assert_ok "node -e '
    const d = JSON.parse(process.argv[1]);
    if (!d.model_installed || !d.preset_configured || !d.download_synced || d.total_examples < 100) process.exit(1);
  ' \"\$STATUS_JSON\"" "status --format=json reports accurate model, preset, sync, and dataset stats"

  # 5. Test `--gdrive` integration with mock rclone in PATH
  assert_ok "'$BIN_PATH' --help | grep -q -- '--gdrive'" "agy-lora-workflow --help documents --gdrive"
  mkdir -p "${TEST_DIR}/mockbin" "${TEST_DIR}/remote_store"
  cat > "${TEST_DIR}/mockbin/rclone" << MOCK_EOF
#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
case "\${1:-}" in
  listremotes)
    echo "gdrive:"
    ;;
  copy)
    shift
    while [[ "\${1:-}" == -* ]]; do shift; done
    src="\$1"; dst="\$2"
    cp -f -- "\$src" "${TEST_DIR}/remote_store/\$(basename -- "\$src")"
    ;;
  copyto)
    shift
    while [[ "\${1:-}" == -* ]]; do shift; done
    src="\$1"; dst="\$2"
    cp -f -- "${TEST_DIR}/remote_store/\$(basename -- "\$src")" "\$dst"
    ;;
  *)
    exit 0
    ;;
esac
MOCK_EOF
  chmod 700 "${TEST_DIR}/mockbin/rclone"

  PATH="${TEST_DIR}/mockbin:${PATH}" "$BIN_PATH" prepare \
    --skip-export \
    --gdrive \
    --remote="gdrive:zerog_lora" \
    --kb-dir="${TEST_DIR}/kb" \
    --claude-dir="${TEST_DIR}/claude" \
    --kit-dir="${TEST_DIR}/kit" \
    --download-dir="${TEST_DIR}/dl/lora_kit" >/dev/null

  assert_ok "[ -s '${TEST_DIR}/remote_store/train_termux.jsonl' ] && [ -s '${TEST_DIR}/remote_store/imatrix_corpus.txt' ] && [ -s '${TEST_DIR}/remote_store/zerog_train_gemma3.ipynb' ]" "prepare --gdrive uploads all 3 kit files via rclone"

  printf 'GGUF\x03\x00\x00\x00remote_gdrive_quantized_model_ok' > "${TEST_DIR}/remote_store/gemma-3-1b-it-zerog-Q4_0.gguf"
  mkdir -p "${TEST_DIR}/models_gd"
  PATH="${TEST_DIR}/mockbin:${PATH}" "$BIN_PATH" install \
    --gdrive \
    --remote="gdrive:zerog_lora" \
    --models-dir="${TEST_DIR}/models_gd" \
    --models-ini="${TEST_DIR}/cfg/models_gd.ini" \
    --min-size-bytes=16 \
    --no-daemon-stop >/dev/null

  assert_ok "[ -s '${TEST_DIR}/models_gd/gemma-3-1b-it-zerog-Q4_0.gguf' ] && [ \"\$(stat -c %a '${TEST_DIR}/models_gd/gemma-3-1b-it-zerog-Q4_0.gguf')\" = '600' ]" "install --gdrive downloads via rclone, validates GGUF, and installs with mode 600"

  assert_ok "grep -q '/content/drive/MyDrive/zerog_lora' '/data/data/com.termux/files/home/taskmgr/share/lora_kit/zerog_train_gemma3.ipynb'" "zerog_train_gemma3.ipynb auto-uses /content/drive/MyDrive/zerog_lora"

  assert_ok "node -e '
    const fs = require(\"node:fs\");
    const nb = JSON.parse(fs.readFileSync(process.argv[1], \"utf8\"));
    const codeCells = nb.cells.filter(c => c.cell_type === \"code\").map(c => c.source.join(\"\"));
    const full = codeCells.join(\"\\n\");
    const required = [
      \"packing=False\",
      \"per_device_train_batch_size=2\",
      \"gradient_accumulation_steps=2\",
      \"num_train_epochs=4\",
      \"warmup_ratio=0.05\",
      \"train_on_responses_only\",
      \"<start_of_turn>user\\\\n\",
      \"<start_of_turn>model\\\\n\",
      \"OUT_DIR.rglob(\x27*.gguf\x27)\",
      \"/root/.unsloth/llama.cpp\",
      \"/content/drive/MyDrive/zerog_lora\"
    ];
    for (const tok of required) {
      if (!full.includes(tok)) { console.error(\"missing in notebook:\", tok); process.exit(1); }
    }
    if (full.includes(\"warmup_steps=10\")) { console.error(\"stale warmup_steps=10 found\"); process.exit(1); }
    if (full.includes(\"glob(\x27*f16*.gguf\x27)\")) { console.error(\"stale non-recursive f16 glob found\"); process.exit(1); }
    const convCells = codeCells.filter(s => s.includes(\"save_pretrained_gguf\") || s.includes(\"llama-quantize\"));
    if (convCells.length !== 1 || !convCells[0].includes(\"/content/drive/MyDrive/zerog_lora\")) {
      console.error(\"expected single unified F16->imatrix->Q4_0 + Drive save cell, found:\", convCells.length);
      process.exit(1);
    }
  ' '/data/data/com.termux/files/home/taskmgr/share/lora_kit/zerog_train_gemma3.ipynb'" "zerog_train_gemma3.ipynb has packing=False, batch=2x2, 4 epochs, warmup_ratio=0.05, train_on_responses_only, and unified F16->imatrix->Q4_0+Drive cell"
fi

echo "------------------------------------------------------------"
echo "LoRA Workflow Automation Tests: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"
[ "$FAIL" -eq 0 ] || exit 1
