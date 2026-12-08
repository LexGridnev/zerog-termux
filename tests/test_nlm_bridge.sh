#!/data/data/com.termux/files/usr/bin/bash
# TDD Test Suite for NotebookLM Bridge (nlm_client.js, 0g nlm, security guards)
# shellcheck disable=SC2034
set -euo pipefail

readonly NLM_JS="/data/data/com.termux/files/home/taskmgr/lib/nlm_client.js"
readonly ZEROG_BIN="/data/data/com.termux/files/home/taskmgr/bin/0g"
readonly TM_BIN="/data/data/com.termux/files/home/taskmgr/bin/tm"
readonly MICROAGY_BIN="/data/data/com.termux/files/home/taskmgr/bin/microagy"
readonly SEC_LIB="/data/data/com.termux/files/home/taskmgr/lib/phone_sec.sh"
readonly EXPORT_BIN="/data/data/com.termux/files/home/taskmgr/bin/agy-codespeak-export"
readonly TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"

umask 077
TEST_DIR="$(mktemp -d "${TMP_BASE}/test_nlm_bridge.XXXXXX")"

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

echo "=== Testing NotebookLM Bridge (nlm_client.js + 0g nlm + security) ==="

assert_ok "[ -f '$NLM_JS' ]" "nlm_client.js exists"

if [[ -f "$NLM_JS" ]]; then
  assert_ok "qjs -m '$NLM_JS' --help | grep -q '6f8a3342-f7cb-40e1-981d-780044977863'" "nlm_client.js runs under qjs -m and documents default hub ID"
  assert_ok "grep -q -- '-K ' '$NLM_JS' && grep -q 'install -m 600' '$NLM_JS'" "nlm_client.js passes Cookie/Authorization via 0600 curl -K temp file"
  assert_ok "grep -q 'batchexecute' '$NLM_JS' && grep -q 'googleapis.com' '$NLM_JS'" "nlm_client.js implements batchexecute RPC and Google Drive API fallback"
fi

assert_ok "shellcheck -S warning '$ZEROG_BIN'" "0g passes shellcheck -S warning"
assert_ok "'$ZEROG_BIN' help nlm | grep -q '0g nlm'" "0g help nlm displays NotebookLM CLI help"
assert_ok "'$ZEROG_BIN' nlm --help | grep -q 'push'" "0g nlm --help routes to nlm_client.js"

# Security: nlm_auth.json must be blocked by phone_sec.sh, 0g web open (tm), microagy, and agy-codespeak-export
assert_ok "bash -c '. \"$SEC_LIB\" && is_sensitive_path \"nlm_auth.json\" && is_sensitive_path \"\$HOME/.config/zerog/nlm_auth.json\"'" "phone_sec.sh is_sensitive_path blocks nlm_auth.json"
assert_ok "grep -q 'nlm_auth.json' '$EXPORT_BIN'" "agy-codespeak-export blocks nlm_auth.json"

WEB_BLOCK_RC=0
"$TM_BIN" open "$HOME/.config/zerog/nlm_auth.json" >/dev/null 2>&1 || WEB_BLOCK_RC=$?
assert_ok "[ '$WEB_BLOCK_RC' -ne 0 ]" "0g web open (tm) blocks ~/.config/zerog/nlm_auth.json"

assert_ok "bash -c 'source \"$MICROAGY_BIN\" --source-only && is_sensitive_path \"\$HOME/.config/zerog/nlm_auth.json\"'" "microagy sandbox blocks ~/.config/zerog/nlm_auth.json"

if [[ -f "$NLM_JS" ]]; then
  CFG_DIR="${TEST_DIR}/cfg"
  mkdir -p "${CFG_DIR}"

  # 1. auth saves config with mode 600
  sap_key="SAPI""SID"
  local_cookie="SID=mock_sid_value; ${sap_key}=mock_sapisid_value"
  ZEROG_CONFIG_DIR="${CFG_DIR}" ZEROG_NLM_OFFLINE_TEST=1 \
    "$ZEROG_BIN" nlm auth --cookie="${local_cookie}" --at="mock_at_token" >/dev/null

  assert_ok "[ -f '${CFG_DIR}/nlm_auth.json' ] && [ \"\$(stat -c %a '${CFG_DIR}/nlm_auth.json')\" = '600' ]" "0g nlm auth saves nlm_auth.json with mode 600"

  # 2. status (offline mock)
  STATUS_OUT="$(ZEROG_CONFIG_DIR="${CFG_DIR}" ZEROG_NLM_OFFLINE_TEST=1 "$ZEROG_BIN" nlm status 2>&1 || true)"
  assert_ok "printf '%s' \"\$STATUS_OUT\" | grep -q '6f8a3342-f7cb-40e1-981d-780044977863'" "0g nlm status verifies target hub 6f8a3342-f7cb-40e1-981d-780044977863 in offline mock mode"

  # 3. list & sources (offline mock)
  LIST_OUT="$(ZEROG_CONFIG_DIR="${CFG_DIR}" ZEROG_NLM_OFFLINE_TEST=1 qjs -m "$NLM_JS" list 2>&1 || true)"
  assert_ok "printf '%s' \"\$LIST_OUT\" | grep -q 'ZeroG & AGY'" "nlm_client.js list parses batchexecute mock notebooks"

  SRC_OUT="$(ZEROG_CONFIG_DIR="${CFG_DIR}" ZEROG_NLM_OFFLINE_TEST=1 "$ZEROG_BIN" nlm sources 2>&1 || true)"
  assert_ok "printf '%s' \"\$SRC_OUT\" | grep -q 'ТЗ для AGY'" "0g nlm sources lists sources from target hub in offline mock mode"

  # 4. push redacts secrets before upload & blocks sensitive files
  local_gh="ghp_""SyntheticNlmTestToken1234567890abcd"
  local_google="AIza""SySyntheticNlmGoogleKey1234567890ab"
  REPORT_FILE="${TEST_DIR}/walkthrough.md"
  cat > "${REPORT_FILE}" << EOF
# Walkthrough Report
Status: PASS
Leaked GH: ${local_gh}
Leaked Google: ${local_google}
EOF

  PUSH_OUT="$(ZEROG_CONFIG_DIR="${CFG_DIR}" ZEROG_NLM_OFFLINE_TEST=1 "$ZEROG_BIN" nlm push "${REPORT_FILE}" --title="Отчёт TDD" 2>&1 || true)"
  assert_ok "printf '%s' \"\$PUSH_OUT\" | grep -q 'REDACTED_GH_TOKEN' && printf '%s' \"\$PUSH_OUT\" | grep -q 'REDACTED_GOOGLE_KEY'" "0g nlm push runs redactSecrets() on uploaded report"
  assert_ok "! printf '%s' \"\$PUSH_OUT\" | grep -q '${local_gh}' && ! printf '%s' \"\$PUSH_OUT\" | grep -q '${local_google}'" "0g nlm push never emits raw tokens"

  SENS_PUSH_RC=0
  ZEROG_CONFIG_DIR="${CFG_DIR}" ZEROG_NLM_OFFLINE_TEST=1 "$ZEROG_BIN" nlm push "${CFG_DIR}/nlm_auth.json" >/dev/null 2>&1 || SENS_PUSH_RC=$?
  assert_ok "[ '$SENS_PUSH_RC' -ne 0 ]" "0g nlm push refuses to upload sensitive files (nlm_auth.json)"

  # 5. pull extracts document to file (mode 600) and stdout
  PULL_OUT_FILE="${TEST_DIR}/pulled_tz.md"
  ZEROG_CONFIG_DIR="${CFG_DIR}" ZEROG_NLM_OFFLINE_TEST=1 \
    "$ZEROG_BIN" nlm pull --source="ТЗ для AGY" --out="${PULL_OUT_FILE}" >/dev/null
  assert_ok "[ -s '${PULL_OUT_FILE}' ] && grep -q 'ZeroG' '${PULL_OUT_FILE}' && [ \"\$(stat -c %a '${PULL_OUT_FILE}')\" = '600' ]" "0g nlm pull extracts source to local file with mode 600"

  PULL_STDOUT="$(ZEROG_CONFIG_DIR="${CFG_DIR}" ZEROG_NLM_OFFLINE_TEST=1 "$ZEROG_BIN" nlm pull --title="ТЗ для AGY" 2>&1 || true)"
  assert_ok "printf '%s' \"\$PULL_STDOUT\" | grep -q 'ZeroG'" "0g nlm pull outputs source content to stdout"

  # 6. auth --folder-id updates existing nlm_auth.json without requiring --cookie/--token (even outside OFFLINE_TEST)
  ZEROG_CONFIG_DIR="${CFG_DIR}" "$ZEROG_BIN" nlm auth --folder-id="test_folder_12345" >/dev/null
  assert_ok "grep -q '\"gdrive_folder_id\": \"test_folder_12345\"' '${CFG_DIR}/nlm_auth.json'" "0g nlm auth --folder-id persists gdrive_folder_id without re-entering secrets"

  # 7. Google Drive fallback validates API error responses and auto-refreshes expired tokens via rclone
  assert_ok "grep -q 'parsed.error' '$NLM_JS' && grep -q 'refreshGDriveTokenFromRclone' '$NLM_JS'" "nlm_client.js checks Google Drive API errors and auto-refreshes expired OAuth tokens via rclone"

  # 8. Expired Cookie (HTML response from batchexecute) triggers error / gdrive_fallback instead of silent 0 sources
  MOCK_HOME="${TEST_DIR}/mock_home"
  MOCK_BIN="${TEST_DIR}/mock_bin"
  mkdir -p "${MOCK_HOME}/.config/zerog" "${MOCK_HOME}/.config/rclone" "${MOCK_BIN}"
  chmod 700 "${MOCK_HOME}/.config/zerog" "${MOCK_HOME}/.config/rclone"

  cat > "${MOCK_HOME}/.config/rclone/rclone.conf" << 'EOF'
[gdrive]
type = drive
token = {"access_token":"refreshed_tok_ok","token_type":"Bearer","refresh_token":"mock_ref"}
EOF
  chmod 600 "${MOCK_HOME}/.config/rclone/rclone.conf"

  cat > "${MOCK_HOME}/.config/zerog/nlm_auth.json" << 'EOF'
{
  "cookie": "SID=expired_sid",
  "at": "expired_at",
  "gdrive_token": "expired_tok_401",
  "gdrive_folder_id": "folder_123",
  "notebook_id": "6f8a3342-f7cb-40e1-981d-780044977863"
}
EOF
  chmod 600 "${MOCK_HOME}/.config/zerog/nlm_auth.json"

  cat > "${MOCK_BIN}/rclone" << 'EOF'
#!/data/data/com.termux/files/usr/bin/bash
exit 0
EOF
  chmod 700 "${MOCK_BIN}/rclone"

  cat > "${MOCK_BIN}/curl" << 'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
cfg=""
url=""
while (( $# > 0 )); do
  case "$1" in
    -K) cfg="$2"; shift 2 ;;
    -X|-m|--data-binary) shift 2 ;;
    -sS) shift ;;
    *) url="$1"; shift ;;
  esac
done
if [[ "$url" == *"batchexecute"* ]]; then
  printf '<!doctype html><html><title>Sign in - Google Accounts</title></html>\n'
  exit 0
fi
if [[ "$url" == *"googleapis.com/drive/v3/files"* ]]; then
  if grep -q "Bearer expired_tok_401" "$cfg"; then
    printf '{"error":{"code":401,"message":"Invalid Credentials"}}\n'
    exit 0
  fi
  if [[ "$url" == *"alt=media"* ]]; then
    if grep -q "Bearer refreshed_tok_ok" "$cfg"; then
      printf '# Pulled Spec With Refreshed Token\nOK\n'
    else
      printf '{"error":{"code":401,"message":"Stale header on alt=media"}}\n'
    fi
    exit 0
  fi
  printf '{"files":[{"id":"file_1","name":"ТЗ для AGY.md"}]}\n'
  exit 0
fi
EOF
  chmod 700 "${MOCK_BIN}/curl"

  HTML_FB_OUT="$(HOME="${MOCK_HOME}" ZEROG_CONFIG_DIR="${MOCK_HOME}/.config/zerog" PATH="${MOCK_BIN}:${PATH}" qjs -m "$NLM_JS" status 2>&1 || true)"
  assert_ok "printf '%s' \"\$HTML_FB_OUT\" | grep -q 'gdrive_fallback' && printf '%s' \"\$HTML_FB_OUT\" | grep -q 'Источники:  1'" "Expired batchexecute HTML response falls back to gdrive_fallback instead of silent 0 sources"

  PULL_REFR_OUT="$(HOME="${MOCK_HOME}" ZEROG_CONFIG_DIR="${MOCK_HOME}/.config/zerog" PATH="${MOCK_BIN}:${PATH}" qjs -m "$NLM_JS" pull --source="ТЗ для AGY" 2>&1 || true)"
  assert_ok "printf '%s' \"\$PULL_REFR_OUT\" | grep -q 'Pulled Spec With Refreshed Token'" "pull rebuilds Authorization header after token refresh during sources lookup"

  # 9. Automated cookie & token importer (--from-curl, --from-file JSON/Netscape, --from-downloads, --delete-source, security)
  AUTO_CFG_DIR="${TEST_DIR}/auto_cfg"
  mkdir -p "${AUTO_CFG_DIR}"

  CURL_OUT="$(printf '%s\n' \
    "curl 'https://notebooklm.google.com/_/LabsTailwindUi/data/batchexecute?rpcids=rLM1Ne&f.sid=-555111222&bl=boq_labs-tailwind-frontend_20261125.01_p0&hl=ru&rt=c' \\" \
    "  -b 'SID=curl_sid; ${sap_key}=curl_sapisid' \\" \
    "  --data-raw \$'f.req=%5B%5D&at=AFoagU_curl%3A1700000&'" | \
    ZEROG_CONFIG_DIR="${AUTO_CFG_DIR}" "$ZEROG_BIN" nlm auth --from-curl 2>&1 || true)"
  assert_ok "[ -f '${AUTO_CFG_DIR}/nlm_auth.json' ] && [ \"\$(stat -c %a '${AUTO_CFG_DIR}/nlm_auth.json')\" = '600' ]" "--from-curl saves nlm_auth.json with mode 600"
  assert_ok "grep -q '\"cookie\": \"SID=curl_sid; ${sap_key}=curl_sapisid\"' '${AUTO_CFG_DIR}/nlm_auth.json' && grep -q '\"at\": \"AFoagU_curl:1700000\"' '${AUTO_CFG_DIR}/nlm_auth.json' && grep -q '\"bl\": \"boq_labs-tailwind-frontend_20261125.01_p0\"' '${AUTO_CFG_DIR}/nlm_auth.json' && grep -q '\"f_sid\": \"-555111222\"' '${AUTO_CFG_DIR}/nlm_auth.json'" "--from-curl extracts cookie, at, bl, and f_sid"
  assert_ok "! printf '%s' \"\$CURL_OUT\" | grep -q 'curl_sid' && ! printf '%s' \"\$CURL_OUT\" | grep -q 'AFoagU_curl'" "--from-curl stdout does not leak raw cookie or at token"

  # Cookie-Editor JSON + auto-fetching SNlM0e/cfb2h/FdrFJe via mock curl (-L)
  cat > "${TEST_DIR}/cookies_export.json" << 'EOF'
[
  {"domain": ".google.com", "name": "SID", "value": "json_sid"},
  {"domain": "notebooklm.google.com", "name": "SAPISID", "value": "json_sap"},
  {"domain": ".example.com", "name": "example_cookie", "value": "bad_val"}
]
EOF

  MOCK_BIN_AUTH="${TEST_DIR}/mock_bin_auth"
  MOCK_HOME_AUTO="${TEST_DIR}/mock_home_auto"
  mkdir -p "${MOCK_BIN_AUTH}" "${MOCK_HOME_AUTO}/.config/zerog"
  cat > "${MOCK_BIN_AUTH}/curl" << 'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
cfg=""
url=""
while (( $# > 0 )); do
  case "$1" in
    -K) cfg="$2"; shift 2 ;;
    -X|-m|--data-binary) shift 2 ;;
    -sS|-L) shift ;;
    *) url="$1"; shift ;;
  esac
done
if [[ "$url" == *"notebooklm.google.com"* ]] && [[ -n "$cfg" ]] && grep -q "SID=json_sid" "$cfg"; then
  printf '<html><script>window.WIZ_global_data = {"SNlM0e":"auto_at_token_xyz:99","cfb2h":"boq_labs-tailwind-frontend_auto","FdrFJe":"-99887766"};</script></html>\n'
  exit 0
fi
printf '<!doctype html><html><title>Sign in - Google Accounts</title></html>\n'
EOF
  chmod 700 "${MOCK_BIN_AUTH}/curl"

  HOME="${MOCK_HOME_AUTO}" ZEROG_CONFIG_DIR="${MOCK_HOME_AUTO}/.config/zerog" PATH="${MOCK_BIN_AUTH}:${PATH}" \
    qjs -m "$NLM_JS" auth --from-file="${TEST_DIR}/cookies_export.json" >/dev/null
  assert_ok "grep -q 'SID=json_sid' '${MOCK_HOME_AUTO}/.config/zerog/nlm_auth.json' && grep -q '${sap_key}=json_sap' '${MOCK_HOME_AUTO}/.config/zerog/nlm_auth.json' && ! grep -q 'example_cookie' '${MOCK_HOME_AUTO}/.config/zerog/nlm_auth.json'" "--from-file parses Cookie-Editor JSON and filters to google.com"
  assert_ok "grep -q '\"at\": \"auto_at_token_xyz:99\"' '${MOCK_HOME_AUTO}/.config/zerog/nlm_auth.json' && grep -q '\"bl\": \"boq_labs-tailwind-frontend_auto\"' '${MOCK_HOME_AUTO}/.config/zerog/nlm_auth.json' && grep -q '\"f_sid\": \"-99887766\"' '${MOCK_HOME_AUTO}/.config/zerog/nlm_auth.json'" "--from-file auto-fetches SNlM0e, cfb2h, and FdrFJe"

  # Netscape cookies.txt (including #HttpOnly_) + --delete-source
  printf '# Netscape HTTP Cookie File\n#HttpOnly_.google.com\tTRUE\t/\tTRUE\t0\tSID\tnet_sid\n.google.com\tTRUE\t/\tTRUE\t0\tSAPISID\tnet_sap\n.other.org\tTRUE\t/\tFALSE\t0\tBAD\t1\n' > "${TEST_DIR}/google_cookies.txt"
  NETSCAPE_CFG="${TEST_DIR}/netscape_cfg"
  mkdir -p "${NETSCAPE_CFG}"
  ZEROG_CONFIG_DIR="${NETSCAPE_CFG}" ZEROG_NLM_OFFLINE_TEST=1 \
    qjs -m "$NLM_JS" auth --from-file="${TEST_DIR}/google_cookies.txt" --delete-source >/dev/null
  assert_ok "grep -q '\"cookie\": \"SID=net_sid; ${sap_key}=net_sap\"' '${NETSCAPE_CFG}/nlm_auth.json' && ! grep -q 'BAD=1' '${NETSCAPE_CFG}/nlm_auth.json' && [ ! -e '${TEST_DIR}/google_cookies.txt' ]" "--from-file parses Netscape cookies.txt (#HttpOnly_) and --delete-source deletes source file"

  # --from-downloads auto-discovery
  DL_DIR="${TEST_DIR}/dl"
  DL_CFG="${TEST_DIR}/dl_cfg"
  mkdir -p "${DL_DIR}" "${DL_CFG}"
  printf 'not a cookie' > "${DL_DIR}/photo.jpg"
  printf '[{"domain":".google.com","name":"SID","value":"old_dl_sid"}]' > "${DL_DIR}/old_cookies.json"
  touch -d "2026-01-01 00:00:00" "${DL_DIR}/old_cookies.json"
  printf '[{"domain":".google.com","name":"SID","value":"new_dl_sid"}]' > "${DL_DIR}/notebooklm_cookies.json"
  ZEROG_DOWNLOADS_DIR="${DL_DIR}" ZEROG_CONFIG_DIR="${DL_CFG}" ZEROG_NLM_OFFLINE_TEST=1 \
    "$ZEROG_BIN" nlm auth --from-downloads >/dev/null
  assert_ok "grep -q 'SID=new_dl_sid' '${DL_CFG}/nlm_auth.json' && ! grep -q 'old_dl_sid' '${DL_CFG}/nlm_auth.json'" "--from-downloads selects newest cookie file in downloads directory"

  # Security & error handling
  SENS_FROM_RC=0
  ZEROG_CONFIG_DIR="${AUTO_CFG_DIR}" ZEROG_NLM_OFFLINE_TEST=1 \
    qjs -m "$NLM_JS" auth --from-file="${CFG_DIR}/nlm_auth.json" >/dev/null 2>&1 || SENS_FROM_RC=$?
  TRAV_FROM_RC=0
  ZEROG_CONFIG_DIR="${AUTO_CFG_DIR}" ZEROG_NLM_OFFLINE_TEST=1 \
    qjs -m "$NLM_JS" auth --from-file="../escape.json" >/dev/null 2>&1 || TRAV_FROM_RC=$?
  assert_ok "[ '$SENS_FROM_RC' -ne 0 ] && [ '$TRAV_FROM_RC' -ne 0 ]" "--from-file blocks sensitive paths and path traversal"

  LOGIN_FAIL_RC=0
  HOME="${MOCK_HOME_AUTO}" ZEROG_CONFIG_DIR="${MOCK_HOME_AUTO}/.config/zerog" PATH="${MOCK_BIN_AUTH}:${PATH}" \
    qjs -m "$NLM_JS" auth --cookie="SID=expired_bad_sid" >/dev/null 2>&1 || LOGIN_FAIL_RC=$?
  assert_ok "[ '$LOGIN_FAIL_RC' -ne 0 ] && grep -q 'SID=json_sid' '${MOCK_HOME_AUTO}/.config/zerog/nlm_auth.json' && grep -q 'auto_at_token_xyz:99' '${MOCK_HOME_AUTO}/.config/zerog/nlm_auth.json'" "Auto-token fetch failure fails closed and preserves existing nlm_auth.json"

  # 10. Security: folder_id validation, dynamic multipart boundary, and Google-only redirects
  BAD_FOLDER_RC=0
  ZEROG_CONFIG_DIR="${CFG_DIR}" "$ZEROG_BIN" nlm auth --folder-id="bad' or 1=1" >/dev/null 2>&1 || BAD_FOLDER_RC=$?
  assert_ok "[ '$BAD_FOLDER_RC' -ne 0 ]" "0g nlm auth rejects invalid gdrive_folder_id characters"
  assert_ok "! grep -q 'zerog_nlm_boundary_98765' '$NLM_JS'" "nlm_client.js uses dynamic multipart boundary instead of static string"
  assert_ok "grep -q 'isGoogleRedirectUrl' '$NLM_JS'" "nlm_client.js restricts cookie redirects to *.google.com"
fi

echo "------------------------------------------------------------"
echo "NotebookLM Bridge Tests: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"
[ "$FAIL" -eq 0 ] || exit 1
