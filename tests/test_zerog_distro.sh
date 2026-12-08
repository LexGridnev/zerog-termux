#!/data/data/com.termux/files/usr/bin/bash
# TDD Test Suite for ZeroG (zerog-termux) Repository Distribution
# shellcheck disable=SC2034
set -e

REPO_DIR="$HOME/zerog-termux"
PASS=0
FAIL=0

assert_ok() {
  local cond="$1"
  local msg="$2"
  if eval "$cond"; then
    echo "✓ PASS: $msg"
    PASS=$((PASS + 1))
  else
    echo "✗ FAIL: $msg"
    FAIL=$((FAIL + 1))
  fi
}

echo "=== Testing ZeroG (zerog-termux) Repository Structure & Scripts ==="

for f in \
  "README.md" \
  "LICENSE" \
  "install.sh" \
  "core/device-probe.sh" \
  "bin/0g" \
  "bin/agy-doctor" \
  "bin/agy-smart" \
  "bin/microagy" \
  "bin/tm" \
  "bin/agy-codespeak-export" \
  "bin/agy-codespeak-specs" \
  "bin/agy-lora-dataset" \
  "bin/agy-lora-workflow" \
  "bin/tmd" \
  "bin/poco-mcp" \
  "share/microagy_kb/termux.md" \
  "share/microagy_kb/zerog.md" \
  "share/microagy_kb/device.md" \
  "share/microagy_kb/software.md" \
  "share/microagy_kb/adb.md" \
  "share/microagy_kb/codespeak.md" \
  "share/microagy_schemas/react_action.schema.json" \
  "share/microagy_grammars/react_action.gbnf" \
  "lib/sysinfo.sh" \
  "lib/procinfo.sh" \
  "lib/supervisor.sh" \
  "lib/jobs_db.js" \
  "lib/api_exporter.sh" \
  "lib/gh_client.js" \
  "lib/hw_accel.sh" \
  "lib/phone_sec.sh" \
  "lib/llm_daemon.sh" \
  "lib/llm_router.js" \
  "lib/llm_client.sh" \
  "lib/llm_hybrid.sh" \
  "lib/termux_ui.sh" \
  "lib/nlm_client.js" \
  "share/termux_ui/github-dark.colors.properties" \
  "share/termux_ui/amoled.colors.properties" \
  "share/termux_ui/termux.properties" \
  "share/termux_ui/inputrc" \
  "share/termux_ui/bashrc.snippet" \
  "share/lora_kit/train_gemma3_termux_colab.py" \
  "share/lora_kit/zerog_train_gemma3.ipynb" \
  "share/lora_kit/train_termux.jsonl" \
  "share/lora_kit/imatrix_corpus.txt" \
  "mcp/server.js" \
  "viewer/index.html" \
  "viewer/manifest.json" \
  "viewer/sw.js" \
  "viewer/icon.svg" \
  "viewer/hook.sh" \
  "viewer/update_meta.sh"; do
  assert_ok "[ -f '$REPO_DIR/$f' ]" "File exists: $f"
done

# Syntax check all shell scripts
for shf in \
  "$REPO_DIR/install.sh" \
  "$REPO_DIR/core/device-probe.sh" \
  "$REPO_DIR/bin/0g" \
  "$REPO_DIR/bin/agy-doctor" \
  "$REPO_DIR/bin/agy-smart" \
  "$REPO_DIR/bin/microagy" \
  "$REPO_DIR/bin/tm" \
  "$REPO_DIR/bin/agy-codespeak-export" \
  "$REPO_DIR/bin/agy-codespeak-specs" \
  "$REPO_DIR/bin/agy-lora-dataset" \
  "$REPO_DIR/bin/agy-lora-workflow" \
  "$REPO_DIR/bin/tmd" \
  "$REPO_DIR/bin/poco-mcp" \
  "$REPO_DIR/lib/sysinfo.sh" \
  "$REPO_DIR/lib/procinfo.sh" \
  "$REPO_DIR/lib/supervisor.sh" \
  "$REPO_DIR/lib/api_exporter.sh" \
  "$REPO_DIR/lib/hw_accel.sh" \
  "$REPO_DIR/lib/phone_sec.sh" \
  "$REPO_DIR/lib/llm_daemon.sh" \
  "$REPO_DIR/lib/llm_client.sh" \
  "$REPO_DIR/lib/llm_hybrid.sh" \
  "$REPO_DIR/lib/termux_ui.sh" \
  "$REPO_DIR/viewer/hook.sh" \
  "$REPO_DIR/viewer/update_meta.sh"; do
  assert_ok "bash -n '$shf'" "Valid bash syntax: $(basename "$shf")"
done

# Test device-probe.sh JSON output
PROBE_JSON=$("$REPO_DIR/core/device-probe.sh" --json)
assert_ok "echo \"\$PROBE_JSON\" | grep -q '\"manufacturer\"'" "device-probe.sh outputs manufacturer"
assert_ok "echo \"\$PROBE_JSON\" | grep -q '\"os_skin\"'" "device-probe.sh outputs os_skin"
assert_ok "echo \"\$PROBE_JSON\" | grep -q '\"phantom_limit\"'" "device-probe.sh outputs phantom_limit"

# Ensure no secrets or tokens exist inside the repo directory
assert_ok "! grep -rnI -E 'ghp_[A-Za-z0-9]{20,}' '$REPO_DIR' >/dev/null 2>&1" "Zero secrets/tokens leaked in repository files"

# Universal product readiness checks (No hardcoded POCO X4 Pro in UI/Doctor, curl|bash bootstrap, README benchmarks)
assert_ok "! grep -q 'POCO X4 Pro' '$REPO_DIR/bin/agy-doctor'" "bin/agy-doctor uses dynamic device model instead of hardcoded POCO X4 Pro"
assert_ok "! grep -q 'POCO' '$REPO_DIR/viewer/manifest.json'" "viewer/manifest.json uses universal ZeroG branding"
assert_ok "grep -q 'tarball' '$REPO_DIR/install.sh'" "install.sh supports standalone curl | bash remote tarball bootstrap"
assert_ok "grep -q '0g boost' '$REPO_DIR/README.md'" "README.md documents 0g boost 5.17x Kryo Gold hardware acceleration"
assert_ok "grep -q 'adb-manager-mcp' '$REPO_DIR/README.md'" "README.md cross-links adb-manager-mcp v2.0 ecosystem"

# Security Hardening Checks
assert_ok "grep -q -- '--addr 127.0.0.1' '$REPO_DIR/bin/tm' && grep -q -- '--no-listing' '$REPO_DIR/bin/tm'" "bin/tm binds darkhttpd strictly to 127.0.0.1 with --no-listing"
assert_ok "grep -q -- '--addr 127.0.0.1' '$REPO_DIR/mcp/server.js' && grep -q -- '--no-listing' '$REPO_DIR/mcp/server.js'" "mcp/server.js binds darkhttpd strictly to 127.0.0.1 with --no-listing"
assert_ok "grep -q -- '--addr 127.0.0.1' '$PREFIX/bin/vmd' && grep -q -- '--no-listing' '$PREFIX/bin/vmd'" "vmd binds darkhttpd strictly to 127.0.0.1 with --no-listing"
assert_ok "grep -q 'sanitizeHtml(marked.parse' '$REPO_DIR/viewer/index.html'" "viewer/index.html sanitizes Markdown HTML output against DOM XSS"
assert_ok "grep -q 'DOMParser' '$REPO_DIR/viewer/index.html' && grep -q 'data:text/html' '$REPO_DIR/viewer/index.html'" "viewer/index.html uses DOMParser tree sanitizer against XSS bypasses"
assert_ok "grep -q \"securityLevel: 'strict'\" '$REPO_DIR/viewer/index.html' && grep -q 'sanitizeHtml(svg)' '$REPO_DIR/viewer/index.html'" "viewer/index.html enforces Mermaid securityLevel: strict and sanitizes SVG output"
assert_ok "grep -q 'function escapeJsAttr' '$REPO_DIR/viewer/index.html'" "viewer/index.html uses escapeJsAttr() to prevent onclick HTML-entity decoding XSS"
assert_ok "grep -q 'isSafeLocalFile' '$REPO_DIR/viewer/index.html'" "viewer/index.html validates ?file= parameter against external URLs and path traversal"
assert_ok "! grep -q 'ln -sfn \"\$BRAIN_DIR\" \"\$VIEWER_DIR/brain\"' '$REPO_DIR/viewer/update_meta.sh'" "viewer/update_meta.sh does not expose raw .system_generated transcripts via brain symlink"
assert_ok "! grep -q 'ln -sfn \"\$CLI_LOG_DIR\" \"\$VIEWER_DIR/cli-logs\"' '$REPO_DIR/viewer/update_meta.sh' && ! grep -q 'ln -sfn \"\$HOME/.agents/skills\" \"\$VIEWER_DIR/skills\"' '$REPO_DIR/viewer/update_meta.sh'" "viewer/update_meta.sh restricts cli-logs and skills to individual safe files (no directory symlinks)"
assert_ok "grep -A 4 'function openDocumentInTab' '$REPO_DIR/viewer/index.html' | grep -q 'isSafeLocalFile' && grep -A 6 'function loadCurrentLog' '$REPO_DIR/viewer/index.html' | grep -q 'isSafeLocalFile'" "viewer/index.html validates URLs with isSafeLocalFile() in openDocumentInTab and loadCurrentLog"
assert_ok "grep -q 'url: TARGET_FILE' '$REPO_DIR/viewer/index.html'" "viewer/index.html initializes openDocTabs[0] with TARGET_FILE"
assert_ok "grep -q 'sha256sum' '$REPO_DIR/install.sh' && ! grep -q 'sha256sum -c - >/dev/null 2>&1 || true' '$REPO_DIR/install.sh'" "install.sh enforces SHA-256 integrity of downloaded CDN libraries and aborts on mismatch"
assert_ok "grep -q 'microagy' '$REPO_DIR/install.sh' && grep -q 'agy-smart' '$REPO_DIR/install.sh' && grep -q 'microagy_kb' '$REPO_DIR/install.sh'" "install.sh installs microagy, agy-smart, and microagy_kb shards"
assert_ok "grep -q 'agy-viewer-pwa-v4' '$REPO_DIR/viewer/sw.js' && grep -q 'caches.delete' '$REPO_DIR/viewer/sw.js'" "viewer/sw.js uses v4 cache cleanup and network-first HTML"
assert_ok "grep -q 'redactSecrets' '$REPO_DIR/bin/agy-codespeak-export' && grep -q 'isSensitivePath' '$REPO_DIR/bin/agy-codespeak-export'" "bin/agy-codespeak-export enforces secret redaction and sensitive path filtering"
assert_ok "grep -q 'setsid' '$REPO_DIR/lib/supervisor.sh' && grep -q '</dev/null' '$REPO_DIR/lib/supervisor.sh'" "lib/supervisor.sh detaches daemons with setsid and /dev/null stdin"
assert_ok "grep -q 'agy-codespeak-export' '$REPO_DIR/install.sh' && grep -q 'agy-codespeak-export' '$REPO_DIR/viewer/update_meta.sh'" "install.sh and viewer/update_meta.sh wire agy-codespeak-export"
assert_ok "grep -q 'agy-codespeak-specs' '$REPO_DIR/install.sh' && grep -q 'agy-codespeak-specs' '$REPO_DIR/viewer/update_meta.sh' && grep -q 'loadCodeSpeakSpecs' '$REPO_DIR/viewer/index.html'" "install.sh, viewer/update_meta.sh, and viewer/index.html wire agy-codespeak-specs"
assert_ok "[ -x '$REPO_DIR/bin/agy-codespeak-specs' ] && [ -f '$REPO_DIR/codespeak.json' ] && [ -f '$REPO_DIR/specs/main.cs.md' ] && [ -f '$REPO_DIR/specs/requirements.json' ]" "Distribution includes agy-codespeak-specs and CodeSpeak specs"

# v2.0 Pre-Release Readiness, Sync Parity & Documentation Checks
assert_ok "grep -q 'agy-lora-dataset' '$REPO_DIR/install.sh' && grep -q 'agy-lora-workflow' '$REPO_DIR/install.sh' && grep -q 'share/lora_kit' '$REPO_DIR/install.sh'" "install.sh installs LoRA toolkit scripts and dataset assets"
assert_ok "grep -q 'system ui apply' '$REPO_DIR/install.sh'" "install.sh applies Termux UI design by default"

if [[ -d "$HOME/taskmgr" ]]; then
  assert_ok "diff -q '$HOME/taskmgr/bin/agy-smart' '$REPO_DIR/bin/agy-smart' >/dev/null" "bin/agy-smart is synced with ~/taskmgr"
  assert_ok "diff -q '$HOME/taskmgr/bin/microagy' '$REPO_DIR/bin/microagy' >/dev/null" "bin/microagy is synced with ~/taskmgr"
  assert_ok "diff -q '$HOME/taskmgr/bin/0g' '$REPO_DIR/bin/0g' >/dev/null" "bin/0g is synced with ~/taskmgr"
  assert_ok "diff -q '$HOME/taskmgr/lib/nlm_client.js' '$REPO_DIR/lib/nlm_client.js' >/dev/null" "lib/nlm_client.js is synced with ~/taskmgr"
fi
if [[ -f "$HOME/agent-viewer/bin/tmd" ]]; then
  assert_ok "diff -q '$HOME/agent-viewer/bin/tmd' '$REPO_DIR/bin/tmd' >/dev/null" "bin/tmd is synced with ~/agent-viewer"
fi
if [[ -f "$HOME/poco-mcp/server.js" ]]; then
  assert_ok "diff -q '$HOME/poco-mcp/server.js' '$REPO_DIR/mcp/server.js' >/dev/null" "mcp/server.js is synced with ~/poco-mcp"
fi

assert_ok "grep -q 'Release-v2\\.0' '$REPO_DIR/README.md'" "README.md advertises Release v2.0"
assert_ok "grep -q 'poco_local_ai' '$REPO_DIR/README.md' && grep -q 'poco_notebooklm' '$REPO_DIR/README.md'" "README.md documents all 9 MCP tools including poco_local_ai and poco_notebooklm"
assert_ok "grep -q '0g system ui' '$REPO_DIR/README.md' && grep -q '0g nlm' '$REPO_DIR/README.md' && grep -q '0g ai' '$REPO_DIR/README.md'" "README.md documents v2.0 CLI groups (0g ai, 0g system ui, 0g nlm)"

assert_ok "shellcheck -S warning '$REPO_DIR/install.sh' '$REPO_DIR/core/device-probe.sh' '$REPO_DIR/bin/0g' '$REPO_DIR/bin/agy-smart' '$REPO_DIR/bin/microagy' '$REPO_DIR/bin/tmd' '$REPO_DIR/lib/termux_ui.sh'" "Core distribution scripts pass shellcheck -S warning"
assert_ok "! grep -rnI -E '(gh[pousr]_[A-Za-z0-9_]{16,}|github_pat_[A-Za-z0-9_]{16,}|AIza[0-9A-Za-z_-]{20,}|sk-[A-Za-z0-9_-]{20,}|ya29\\.[0-9A-Za-z_-]{15,}|BEGIN [A-Z ]*PRIVATE KEY)' '$REPO_DIR' >/dev/null 2>&1" "Expanded secret-leak scan is clean across entire repository"

echo "------------------------------------------------------------"
echo "ZeroG Repo Distribution Tests: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"

[ "$FAIL" -eq 0 ] || exit 1
