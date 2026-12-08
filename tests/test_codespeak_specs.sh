#!/data/data/com.termux/files/usr/bin/bash
# TDD suite for CodeSpeak specification validator & Agent Viewer indexer (agy-codespeak-specs).
set -euo pipefail

export PATH="/data/data/com.termux/files/usr/bin:/data/data/com.termux/files/home/taskmgr/bin:${PATH}"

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

echo "=== CodeSpeak Specifications TDD Test Suite ==="

readonly VALIDATOR="$HOME/taskmgr/bin/agy-codespeak-specs"
readonly TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
umask 077
TMP_SANDBOX="$(mktemp -d "$TMP_BASE/test_cs_specs.XXXXXX")"
cleanup() {
  rm -rf "$TMP_SANDBOX"
}
trap cleanup EXIT

assert_ok '[ -x "$VALIDATOR" ]' "agy-codespeak-specs exists and is executable"
assert_ok '[ -L "$PREFIX/bin/agy-codespeak-specs" ] || [ -x "$PREFIX/bin/agy-codespeak-specs" ]' "agy-codespeak-specs is exposed in \$PREFIX/bin"

if command -v shellcheck >/dev/null 2>&1 && [ -f "$VALIDATOR" ]; then
  assert_ok 'shellcheck "$VALIDATOR" >/dev/null 2>&1' "agy-codespeak-specs passes shellcheck"
fi

# 1. Manifests and spec files exist for all 4 CodeSpeak-indexed projects
assert_ok '[ -f "$HOME/taskmgr/codespeak.json" ]' "taskmgr/codespeak.json exists"
assert_ok '[ -f "$HOME/poco-mcp/codespeak.json" ]' "poco-mcp/codespeak.json exists"
assert_ok '[ -f "$HOME/zerog-termux/codespeak.json" ]' "zerog-termux/codespeak.json exists"
assert_ok '[ -f "$HOME/agent-viewer/specs/codespeak.json" ]' "agent-viewer/specs/codespeak.json exists (preserving telemetry codespeak.json)"

for proj in taskmgr poco-mcp agent-viewer zerog-termux; do
  assert_ok "[ -f \"$HOME/$proj/specs/main.cs.md\" ]" "$proj/specs/main.cs.md exists"
  assert_ok "[ -f \"$HOME/$proj/specs/requirements.json\" ]" "$proj/specs/requirements.json exists"
done

# Modular sub-specs for taskmgr
for subspec in zero_g_cli.cs.md local_ai_agent.cs.md supervisor.cs.md codespeak_export.cs.md security.cs.md; do
  assert_ok "[ -f \"$HOME/taskmgr/specs/$subspec\" ]" "taskmgr/specs/$subspec modular spec exists"
done

# Preserve agent-viewer live telemetry codespeak.json structure
assert_ok 'node -e '\''const d=JSON.parse(require("fs").readFileSync(process.env.HOME+"/agent-viewer/codespeak.json","utf8")); if(!Array.isArray(d.projects)) process.exit(1);'\''' "agent-viewer/codespeak.json retains telemetry projects array"

# 2. Validator passes on real projects
if [ -x "$VALIDATOR" ]; then
  assert_ok '"$VALIDATOR" --validate >/dev/null 2>&1' "agy-codespeak-specs --validate succeeds across all 4 projects"

  # 3. Security & edge-case rejection tests using isolated sandbox project
  mkdir -p "$TMP_SANDBOX/bad_lines/specs" "$TMP_SANDBOX/bad_secret/specs"
  printf 'line1\nline2\n' > "$TMP_SANDBOX/bad_lines/src.txt"
  cat << 'EOF' > "$TMP_SANDBOX/bad_lines/codespeak.json"
{
  "version": "0.1.0",
  "specs": ["specs/main.cs.md"],
  "requirements_file": "specs/requirements.json",
  "whitelisted_files": ["src.txt"]
}
EOF
  printf '# BadLines\n\n## Accepts\nTest.\n' > "$TMP_SANDBOX/bad_lines/specs/main.cs.md"
  cat << 'EOF' > "$TMP_SANDBOX/bad_lines/specs/requirements.json"
{
  "project": "bad_lines",
  "requirements": [
    {
      "id": "r1",
      "specFile": "specs/main.cs.md",
      "category": "functional",
      "statement": "The system shall test line bounds",
      "slots": {
        "scope": "the system",
        "preconditions": [],
        "verb": "test",
        "object": "line bounds",
        "modifiers": []
      },
      "quote": "test",
      "source": { "sessionId": "s1", "author": "user" },
      "code": [{ "file": "src.txt", "lines": [1, 9999] }]
    }
  ]
}
EOF
  assert_ok '! "$VALIDATOR" --validate --project="$TMP_SANDBOX/bad_lines" >/dev/null 2>&1' "Validator rejects out-of-range source line references"

  # Synthetic token constructed via concatenation so repo scanners never false-positive
  printf 'line1\n' > "$TMP_SANDBOX/bad_secret/src.txt"
  cp "$TMP_SANDBOX/bad_lines/codespeak.json" "$TMP_SANDBOX/bad_secret/codespeak.json"
  SYNTH_TOK="ghp_""TestSecretToken0123456789abc"
  printf '# BadSecret\n\nLeaked: %s\n' "$SYNTH_TOK" > "$TMP_SANDBOX/bad_secret/specs/main.cs.md"
  sed 's/9999/1/' "$TMP_SANDBOX/bad_lines/specs/requirements.json" > "$TMP_SANDBOX/bad_secret/specs/requirements.json"
  assert_ok '! "$VALIDATOR" --validate --project="$TMP_SANDBOX/bad_secret" >/dev/null 2>&1' "Validator rejects leaked credentials in specs"

  # Flag injection guard
  assert_ok '! "$VALIDATOR" --unknown-flag >/dev/null 2>&1' "Validator rejects unknown flags safely"

  # 4. Index JSON generation and clean publishing
  OUT_IDX="$TMP_SANDBOX/codespeak_specs.json"
  PUB_DIR="$TMP_SANDBOX/_specs"
  assert_ok '"$VALIDATOR" --index-json="$OUT_IDX" --publish-dir="$PUB_DIR" >/dev/null 2>&1' "agy-codespeak-specs --index-json generates spec index and published .cs.md files"
  assert_ok '[ -s "$OUT_IDX" ] && [ -f "$PUB_DIR/taskmgr/main.cs.md" ] && [ -f "$PUB_DIR/poco-mcp/main.cs.md" ]' "Published _specs/<proj>/main.cs.md files exist and are non-empty"
  assert_ok 'node -e '\''const fs=require("fs"); const idx=JSON.parse(fs.readFileSync(process.argv[1],"utf8")); if(!Array.isArray(idx.projects)||idx.projects.length!==4) process.exit(1); for(const p of idx.projects){ if(!p.specs||p.specs.length<1||!p.requirements||p.requirements.length<3) process.exit(1); }'\'' "$OUT_IDX"' "codespeak_specs.json indexes all 4 projects with specs and >=3 requirements each"

  # 5. Offline cache fallback & summary analytics in agy-codespeak-specs and codespeak_facts.sh
  FAKE_CACHE="$TMP_SANDBOX/cs_cache/projects"
  FAKE_TASKMGR_KEY="$(node -e 'console.log(encodeURIComponent(process.env.HOME + "/taskmgr"))')"
  mkdir -p "$FAKE_CACHE/$FAKE_TASKMGR_KEY"
  cat << EOF > "$FAKE_CACHE/$FAKE_TASKMGR_KEY/index.json"
{"path":"${HOME}/taskmgr","sessionCount":7,"messageCount":450,"userMessageCount":70,"outputTokens":510,"editCallCount":333,"vibenessPercent":95,"vibedFileCount":37,"totalFileCount":39,"calculationStatus":"done"}
EOF
  cat << 'EOF' > "$FAKE_CACHE/$FAKE_TASKMGR_KEY/words.json"
{"freq":{"optimization":9,"codespeak":6,"termux":4}}
EOF
  CS_HELPER_CACHE_DIR="$FAKE_CACHE" "$VALIDATOR" --project="$HOME/taskmgr" --index-json="$TMP_SANDBOX/cached_idx.json" --publish-dir="$TMP_SANDBOX/cached_pub" >/dev/null 2>&1
  assert_ok 'node -e '\''const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); const p=d.projects[0]; if(!d.summary||d.summary.totalSpecs<6||p.telemetry.vibenessPercent!==95||!Array.isArray(p.telemetry.topWords)||p.telemetry.topWords[0].word!=="optimization") process.exit(1);'\'' "$TMP_SANDBOX/cached_idx.json"' "agy-codespeak-specs uses offline helper cache + words.json and exports summary totals"

  FACTS_BIN="$HOME/.agents/skills/codespeak-local/scripts/codespeak_facts.sh"
  if [ -x "$FACTS_BIN" ] || [ -f "$FACTS_BIN" ]; then
    assert_ok 'CS_SPECS_INDEX="$TMP_SANDBOX/cached_idx.json" CS_HELPER_CACHE_DIR="$FAKE_CACHE" bash "$FACTS_BIN" --json | node -e '\''const d=JSON.parse(require("fs").readFileSync(0,"utf8")); if(!d.totals||d.totals.totalSpecs<6||d.projects[0].vibenessPercent!==95||!Array.isArray(d.projects[0].topWords)||d.projects[0].topWords[0].word!=="optimization") process.exit(1);'\''' "codespeak_facts.sh merges offline cache + words.json and outputs totals"
  fi
fi

echo "------------------------------------------------------------"
echo "CodeSpeak Specs Test Results: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"

[ "$FAIL" -eq 0 ] || exit 1
