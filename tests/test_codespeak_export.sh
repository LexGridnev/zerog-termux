#!/data/data/com.termux/files/usr/bin/bash
# Unit & integration tests for agy-codespeak-export (Antigravity -> CodeSpeak exporter).

set -euo pipefail

readonly TEST_BIN="/data/data/com.termux/files/home/taskmgr/bin/agy-codespeak-export"
readonly TMP_BASE="/data/data/com.termux/files/usr/tmp/test_codespeak_$$"

err() {
  echo "[ERROR] $*" >&2
}

cleanup() {
  rm -rf "${TMP_BASE}"
}
trap cleanup EXIT

main() {
  umask 077
  mkdir -p "${TMP_BASE}/brain/conv-1/.system_generated/logs"
  mkdir -p "${TMP_BASE}/brain/conv-2/.system_generated/logs"
  mkdir -p "${TMP_BASE}/brain/conv-noncoding/.system_generated/logs"
  mkdir -p "${TMP_BASE}/brain/conv-multi/.system_generated/logs"
  mkdir -p "${TMP_BASE}/brain/conv-zerog/.system_generated/logs"
  mkdir -p "${TMP_BASE}/brain/conv-legacy/.system_generated/logs"
  mkdir -p "${TMP_BASE}/out/-data-data-com-termux-files-home-taskmgr"

  # Pre-populate a stale .jsonl file that must be pruned on re-export
  echo '{"type":"user","cwd":"/data/data/com.termux/files/home/taskmgr"}' > "${TMP_BASE}/out/-data-data-com-termux-files-home-taskmgr/stale-old.jsonl"

  # Build synthetic tokens via concatenation so literal secrets never appear in repo
  local tok_gh="ghp_""FakeSecretToken1234567890abcdefghij"
  local tok_google="AIza""SyFakeTestApiKey1234567890abcdefg"
  local tok_openai="sk-""FakeOpenAISecretKey1234567890abcdef"
  local tok_oauth="ya29.""FakeOAuthAccessToken1234567890abcd"
  local tok_cookie="__Secure-1PSID=""FakeCookieSecretValue123456789"

  cat > "${TMP_BASE}/brain/conv-1/.system_generated/logs/transcript.jsonl" <<EOF
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-13T10:00:00Z","content":"<USER_REQUEST>\ncreate hello.sh and fix <div>hi</div> with ${tok_gh} and ${tok_google} and ${tok_openai} and ${tok_oauth} and ${tok_cookie}\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: 2026-11-13T12:00:00+02:00.\n</ADDITIONAL_METADATA>"}
{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-13T10:00:05Z","content":"Creating hello.sh now.","tool_calls":[{"name":"write_file","args":{"Path":"\"/data/data/com.termux/files/home/taskmgr/bin/hello.sh\"","Content":"\"#!/bin/sh\\nTOKEN=${tok_gh}\\necho hello\\n\""}},{"name":"edit_file","args":{"Path":"\"/data/data/com.termux/files/home/taskmgr/bin/hello.sh\"","Target":"\"echo hello\"","Replacement":"\"echo world\""}},{"name":"write_file","args":{"Path":"\"/data/data/com.termux/files/home/taskmgr/.env\"","Content":"\"SECRET=123\""}},{"name":"write_file","args":{"Path":"\"/data/data/com.termux/files/home/.gemini/antigravity/mcp_config.json\"","Content":"\"SECRET=123\""}},{"name":"edit_file","args":{"Path":"\"/data/data/com.termux/files/home/.config/zerog/github_token\"","Target":"\"a\"","Replacement":"\"b\""}},{"name":"write_file","args":{"Path":"\"/data/data/com.termux/files/home/.config/rclone/rclone.conf\"","Content":"\"SECRET\""}},{"name":"write_file","args":{"Path":"\"/data/data/com.termux/files/home/.gemini/settings.json\"","Content":"\"SECRET\""}},{"name":"write_file","args":{"Path":"\"/data/data/com.termux/files/home/.termux/termux.properties\"","Content":"\"SECRET\""}},{"name":"write_file","args":{"Path":"\"/data/data/com.termux/files/home/.claude/projects/leak.jsonl\"","Content":"\"SECRET\""}},{"name":"write_file","args":{"Path":"\"/data/data/com.termux/files/home/taskmgr/../pwn.txt\"","Content":"\"SECRET\""}}]}
{"step_index":2,"source":"SYSTEM","type":"USER_INPUT","status":"DONE","created_at":"2026-11-13T10:01:00Z","content":"<SYSTEM_MESSAGE>\nBackground task completed\n</SYSTEM_MESSAGE>"}
EOF

  cat > "${TMP_BASE}/brain/conv-2/.system_generated/logs/transcript.jsonl" <<'EOF'
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-14T10:00:00Z","content":"<USER_REQUEST>\nupdate agent-viewer index.html\n</USER_REQUEST>"}
{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-14T10:00:05Z","content":"Updating agent-viewer now.","tool_calls":[{"name":"edit_file","args":{"Path":"\"/data/data/com.termux/files/home/agent-viewer/index.html\"","Target":"\"old\"","Replacement":"\"new\""}}]}
EOF

  cat > "${TMP_BASE}/brain/conv-noncoding/.system_generated/logs/transcript.jsonl" <<'EOF'
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-14T11:00:00Z","content":"<USER_REQUEST>\ncar is turning my bt on\n</USER_REQUEST>"}
{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-14T11:00:05Z","content":"Check Android Bluetooth Auto Connect settings.","tool_calls":[]}
EOF

  cat > "${TMP_BASE}/brain/conv-multi/.system_generated/logs/transcript.jsonl" <<'EOF'
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-14T12:00:00Z","content":"<USER_REQUEST>\nTaskmgr fix\n</USER_REQUEST>"}
{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-14T12:00:05Z","content":"Fixing taskmgr script.","tool_calls":[{"name":"write_file","args":{"Path":"\"/data/data/com.termux/files/home/taskmgr/bin/foo.sh\"","Content":"\"#!/bin/sh\\necho foo\\n\""}}]}
{"step_index":2,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-14T12:01:00Z","content":"<USER_REQUEST>\nViewer fix\n</USER_REQUEST>"}
{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-14T12:01:05Z","content":"Fixing agent-viewer app.","tool_calls":[{"name":"edit_file","args":{"Path":"\"/data/data/com.termux/files/home/agent-viewer/app.js\"","Target":"\"a\"","Replacement":"\"b\""}}]}
EOF

  cat > "${TMP_BASE}/brain/conv-zerog/.system_generated/logs/transcript.jsonl" <<'EOF'
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-14T13:00:00Z","content":"<USER_REQUEST>\nupdate zerog-termux installer\n</USER_REQUEST>"}
{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-14T13:00:05Z","content":"Updating install.sh.","tool_calls":[{"name":"edit_file","args":{"Path":"\"/data/data/com.termux/files/home/zerog-termux/install.sh\"","Target":"\"v1\"","Replacement":"\"v2\""}}]}
EOF

  cat > "${TMP_BASE}/brain/conv-legacy/.system_generated/logs/transcript.jsonl" <<EOF
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-12T09:00:00Z","content":"<USER_REQUEST>\ncreate legacy module in poco-mcp\n</USER_REQUEST>"}
{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-12T09:00:05Z","content":"Writing legacy.js and patching server.js.","tool_calls":[{"name":"write_to_file","args":{"TargetFile":"/data/data/com.termux/files/home/poco-mcp/legacy.js","CodeContent":"// TOKEN=${tok_gh}\\nconsole.log(1);\\n","Overwrite":true}},{"name":"replace_file_content","args":{"TargetFile":"/data/data/com.termux/files/home/poco-mcp/server.js","TargetContent":"oldLine()","ReplacementContent":"newLine('${tok_openai}')"}},{"name":"multi_replace_file_content","args":{"TargetFile":"/data/data/com.termux/files/home/poco-mcp/server.js","ReplacementChunks":[{"TargetContent":"a()","ReplacementContent":"b()"}]}},{"name":"write_to_file","args":{"TargetFile":"/data/data/com.termux/files/home/poco-mcp/.env","CodeContent":"SECRET=leaked"}}]}
EOF

  if [[ ! -x "${TEST_BIN}" ]]; then
    err "Exporter binary not found or not executable: ${TEST_BIN}"
    exit 1
  fi

  "${TEST_BIN}" --brain-dir="${TMP_BASE}/brain" --out-dir="${TMP_BASE}/out"

  local out_file="${TMP_BASE}/out/-data-data-com-termux-files-home-taskmgr/conv-1.jsonl"
  if [[ ! -s "${out_file}" ]]; then
    err "Expected output file not created: ${out_file}"
    exit 1
  fi

  local viewer_file="${TMP_BASE}/out/-data-data-com-termux-files-home-agent-viewer/conv-2.jsonl"
  if [[ ! -s "${viewer_file}" ]]; then
    err "Expected agent-viewer project session file not created: ${viewer_file}"
    exit 1
  fi

  local zerog_file="${TMP_BASE}/out/-data-data-com-termux-files-home-zerog-termux/conv-zerog.jsonl"
  if [[ ! -s "${zerog_file}" ]]; then
    err "Expected zerog-termux project session file not created: ${zerog_file}"
    exit 1
  fi

  # Non-coding conversation must NOT be exported into taskmgr or anywhere else
  if find "${TMP_BASE}/out" -name "*conv-noncoding*" | grep -q .; then
    err "Non-coding conversation should not be exported"
    exit 1
  fi

  # Stale .jsonl file must be removed on re-export
  if [[ -e "${TMP_BASE}/out/-data-data-com-termux-files-home-taskmgr/stale-old.jsonl" ]]; then
    err "Stale .jsonl file was not cleaned up during re-export"
    exit 1
  fi

  # Secret redaction assertions
  if grep -qE "FakeSecretToken|FakeTestApiKey|FakeOpenAISecretKey|FakeOAuthAccessToken|FakeCookieSecretValue" "${out_file}"; then
    err "Raw secret token leaked into exported JSONL"
    exit 1
  fi
  if ! grep -q '\[REDACTED_' "${out_file}"; then
    err "Expected [REDACTED_*] marker in exported JSONL"
    exit 1
  fi

  # Sensitive path filtering assertions
  if grep -qE '\.env"|mcp_config\.json|github_token|rclone\.conf|settings\.json|termux\.properties|leak\.jsonl|pwn\.txt' "${out_file}"; then
    err "Sensitive file path was not filtered from exported tool_use records"
    exit 1
  fi

  # cleanUserText preserves user HTML tags and skips <SYSTEM_MESSAGE>-only entries
  if ! grep -q '<div>hi</div>' "${out_file}"; then
    err "User-written HTML tag <div>hi</div> was stripped by cleanUserText"
    exit 1
  fi
  if grep -q 'Background task completed' "${out_file}"; then
    err "<SYSTEM_MESSAGE>-only entry was not skipped"
    exit 1
  fi

  # Multi-project turn partitioning without duplicating prompts across projects
  local multi_tm="${TMP_BASE}/out/-data-data-com-termux-files-home-taskmgr/conv-multi-taskmgr.jsonl"
  local multi_av="${TMP_BASE}/out/-data-data-com-termux-files-home-agent-viewer/conv-multi-agent-viewer.jsonl"
  if [[ ! -s "${multi_tm}" ]] || [[ ! -s "${multi_av}" ]]; then
    err "Multi-project conversation was not split into project-specific session files"
    exit 1
  fi
  if ! grep -q 'Taskmgr fix' "${multi_tm}" || grep -q 'Viewer fix' "${multi_tm}" || grep -q 'app\.js' "${multi_tm}"; then
    err "conv-multi-taskmgr.jsonl contains cross-project turns (duplication bug)"
    exit 1
  fi
  if ! grep -q 'Viewer fix' "${multi_av}" || grep -q 'Taskmgr fix' "${multi_av}" || grep -q 'foo\.sh' "${multi_av}"; then
    err "conv-multi-agent-viewer.jsonl contains cross-project turns (duplication bug)"
    exit 1
  fi

  if ! grep -q '"type":"user"' "${out_file}"; then
    err "Missing user message in exported JSONL"
    exit 1
  fi

  if grep -q '<USER_REQUEST>' "${out_file}"; then
    err "Unstripped <USER_REQUEST> tag found in exported JSONL"
    exit 1
  fi

  if ! grep -q '"name":"Write"' "${out_file}"; then
    err "Missing mapped Write tool_use in exported JSONL"
    exit 1
  fi

  if ! grep -q '"name":"Edit"' "${out_file}"; then
    err "Missing mapped Edit tool_use in exported JSONL"
    exit 1
  fi

  # Legacy tool mapping (write_to_file, replace_file_content, multi_replace_file_content) + redaction + .env filtering
  local legacy_file="${TMP_BASE}/out/-data-data-com-termux-files-home-poco-mcp/conv-legacy.jsonl"
  if [[ ! -s "${legacy_file}" ]]; then
    err "Expected legacy-tools session file not created: ${legacy_file}"
    exit 1
  fi
  if ! grep -q '"name":"Write"' "${legacy_file}" || ! grep -q 'legacy.js' "${legacy_file}"; then
    err "write_to_file was not mapped to Claude Write tool_use"
    exit 1
  fi
  if ! grep -q '"name":"Edit"' "${legacy_file}" || ! grep -q 'newLine' "${legacy_file}" || ! grep -q 'b()' "${legacy_file}"; then
    err "replace_file_content / multi_replace_file_content was not mapped to Claude Edit tool_use"
    exit 1
  fi
  if grep -q "FakeSecretToken\|FakeOpenAISecretKey" "${legacy_file}" || grep -q '\.env"' "${legacy_file}"; then
    err "Secret or .env leaked in legacy-tools session export"
    exit 1
  fi

  # Incremental write check: second run on unchanged inputs keeps mtimeMs intact while pruning stale files
  local mtime_before
  mtime_before="$(node -e 'console.log(require("fs").statSync(process.argv[1]).mtimeMs)' "${legacy_file}")"
  sleep 0.05
  echo '{"type":"user"}' > "${TMP_BASE}/out/-data-data-com-termux-files-home-taskmgr/stale-extra.jsonl"
  "${TEST_BIN}" --brain-dir="${TMP_BASE}/brain" --out-dir="${TMP_BASE}/out"
  local mtime_after
  mtime_after="$(node -e 'console.log(require("fs").statSync(process.argv[1]).mtimeMs)' "${legacy_file}")"
  if [[ "${mtime_before}" != "${mtime_after}" ]]; then
    err "Unchanged session JSONL was rewritten unnecessarily (${mtime_before} -> ${mtime_after})"
    exit 1
  fi
  if [[ -e "${TMP_BASE}/out/-data-data-com-termux-files-home-taskmgr/stale-extra.jsonl" ]]; then
    err "Incremental prune did not remove stale-extra.jsonl"
    exit 1
  fi

  echo "PASS: test_codespeak_export (all assertions succeeded)"
}

main "$@"
