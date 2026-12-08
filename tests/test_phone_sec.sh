#!/data/data/com.termux/files/usr/bin/bash
# TDD Test Suite for Phone Security Scanner (0g sec / lib/phone_sec.sh)
set -e

echo "=== Testing Android Phone Security Scanner (0g sec) ==="

PASSED=0
FAILED=0

verify() {
  local desc="$1"
  shift
  if "$@"; then
    echo "✓ PASS: $desc"
    PASSED=$((PASSED + 1))
  else
    echo "✗ FAIL: $desc"
    FAILED=$((FAILED + 1))
  fi
}

SEC_LIB="$HOME/taskmgr/lib/phone_sec.sh"
verify "lib/phone_sec.sh exists" test -f "$SEC_LIB"

if [ -f "$SEC_LIB" ]; then
  . "$SEC_LIB"

  REPORT=$(run_phone_security_audit)
  verify "Audit outputs Bootloader & Verified Boot section" bash -c "echo \"\$1\" | grep -q 'Verified Boot'" _ "$REPORT"
  verify "Audit outputs Encryption (FBE) status" bash -c "echo \"\$1\" | grep -q 'encrypted'" _ "$REPORT"
  verify "Audit outputs SELinux & Root check" bash -c "echo \"\$1\" | grep -q 'SELinux'" _ "$REPORT"
  verify "Audit outputs CPU Spectre/Meltdown & Seccomp sandbox check" bash -c "echo \"\$1\" | grep -q 'Spectre' && echo \"\$1\" | grep -q 'Seccomp'" _ "$REPORT"
  verify "Audit outputs Home/Token permissions & Risk Warnings" bash -c "echo \"\$1\" | grep -q 'Home Permissions' && echo \"\$1\" | grep -q 'Рекомендации'" _ "$REPORT"
  verify "Audit outputs Security Score" bash -c "echo \"\$1\" | grep -qE 'SCORE|Оценка безопасности'" _ "$REPORT"

  JSON_OUT=$(run_phone_security_audit --json)
  verify "Audit --json outputs valid JSON with score" bash -c "echo \"\$1\" | grep -q '\"score\":'" _ "$JSON_OUT"
  verify "Audit --json includes verified_boot field" bash -c "echo \"\$1\" | grep -q '\"verified_boot\":'" _ "$JSON_OUT"
  verify "Audit --json includes seccomp_mode and home_mode fields" bash -c "echo \"\$1\" | grep -q '\"seccomp_mode\":' && echo \"\$1\" | grep -q '\"home_mode\":'" _ "$JSON_OUT"
  verify "Audit --json includes history_token_leaks and world_writable_files fields" bash -c "echo \"\$1\" | grep -q '\"history_token_leaks\":' && echo \"\$1\" | grep -q '\"world_writable_files\":'" _ "$JSON_OUT"

  DEEP_OUT=$(run_phone_security_audit --deep)
  verify "Audit --deep outputs Package Integrity (dpkg), Persistence/LD_PRELOAD, TLS MITM, and /sdcard secret scan" bash -c "echo \"\$1\" | grep -q 'Package Integrity' && echo \"\$1\" | grep -q 'TLS / MITM' && echo \"\$1\" | grep -q 'Shared Storage'" _ "$DEEP_OUT"

  verify "Audit --json includes open_ports_visibility field" bash -c "echo \"\$1\" | grep -q '\"open_ports_visibility\":'" _ "$JSON_OUT"
  if [ ! -r /proc/net/tcp ]; then
    verify "Audit reports SELinux-restricted port visibility honestly instead of unconditional Open ports: 0" bash -c "echo \"\$1\" | grep -qiE 'Open ports:.*SELinux|restricted'" _ "$REPORT"
  fi

  TMP_SEC_DIR="$PREFIX/tmp/test_sec_paths_$$"
  mkdir -p "$TMP_SEC_DIR"
  ln -sfn "$HOME/.config/zerog/github_token" "$TMP_SEC_DIR/harmless.md"
  verify "is_sensitive_path blocks relative dotfiles and credentials (.env, .bashrc, .bash_history, .netrc, auth.json)" bash -c "
    . '$SEC_LIB' &&
    is_sensitive_path '.env' &&
    is_sensitive_path '.ENV' &&
    is_sensitive_path '.bashrc' &&
    is_sensitive_path '.bash_history' &&
    is_sensitive_path '.netrc' &&
    is_sensitive_path 'Auth.json' &&
    is_sensitive_path 'mcp_config.json' &&
    is_sensitive_path '.gemini/antigravity-cli/settings.json' &&
    is_sensitive_path '.claude/projects/conv.jsonl' &&
    is_sensitive_path '.codespeak/cache/idx.json' &&
    is_sensitive_path 'id_rsa' &&
    is_sensitive_path 'id_ed25519' &&
    is_sensitive_path 'rclone.conf' &&
    is_sensitive_path 'RCLONE.CONF' &&
    is_sensitive_path '/sdcard/Download/rclone.conf'
  "
  verify "is_sensitive_path resolves symlinks and blocks link to sensitive file" bash -c "
    . '$SEC_LIB' &&
    is_sensitive_path '$TMP_SEC_DIR/harmless.md'
  "
  verify "is_sensitive_path allows normal documentation markdown files" bash -c "
    . '$SEC_LIB' &&
    ! is_sensitive_path '$HOME/MANUAL_RU.md' &&
    ! is_sensitive_path '$HOME/taskmgr/specs/security.cs.md'
  "
  verify "phone_sec.sh batches Android properties via single getprop pass (load_android_props)" bash -c "
    grep -q '^load_android_props()' '$SEC_LIB' &&
    [ \"\$(grep -c 'getprop ro\.' '$SEC_LIB' || true)\" -eq 0 ]
  "
  verify "is_sensitive_path blocks literal newlines and carriage returns" bash -c "
    . '$SEC_LIB' &&
    is_sensitive_path \$'safe.md\n.env' &&
    is_sensitive_path \$'safe.md\r.env'
  "
  verify "Audit --json outputs valid JSON parseable by qjs" qjs -e 'JSON.parse(scriptArgs[0])' "$JSON_OUT"
  verify "phone_sec.sh shared-storage scan covers cookies, nlm, auth json, rclone.conf, and secret files" bash -c "
    grep -q '\*cookie\*' '$SEC_LIB' &&
    grep -q '\*nlm\*' '$SEC_LIB' &&
    grep -q 'rclone.conf' '$SEC_LIB' &&
    grep -q 'nlm_auth.json' '$SEC_LIB' &&
    grep -q 'SAPISID' '$SEC_LIB'
  "
  rm -rf "$TMP_SEC_DIR"
fi

OG_OUT=$("$HOME/taskmgr/bin/0g" sec 2>&1 || true)
verify "'0g sec' CLI command is wired and outputs security report" bash -c "echo \"\$1\" | grep -q 'Verified Boot'" _ "$OG_OUT"

echo "------------------------------------------------------------"
echo "Phone Security Tests: Passed: $PASSED | Failed: $FAILED"
echo "------------------------------------------------------------"

[ "$FAILED" -eq 0 ] || exit 1
