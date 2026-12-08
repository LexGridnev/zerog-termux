#!/data/data/com.termux/files/usr/bin/bash
# TDD Test Suite for ZeroG Termux UI & Functional Ergonomics (0g system ui)
set -e

TASKMGR_DIR="$HOME/taskmgr"
LIB_FILE="$TASKMGR_DIR/lib/termux_ui.sh"
BIN_0G="$TASKMGR_DIR/bin/0g"
TPL_DIR="$TASKMGR_DIR/share/termux_ui"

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

echo "=== Testing ZeroG Termux UI Templates, Library & CLI ==="

# 1. Syntax & Lint
assert_ok "[ -f '$LIB_FILE' ]" "Library exists: lib/termux_ui.sh"
assert_ok "bash -n '$LIB_FILE'" "Valid bash syntax: lib/termux_ui.sh"
assert_ok "bash -n '$BIN_0G'" "Valid bash syntax: bin/0g"
if command -v shellcheck >/dev/null 2>&1; then
  assert_ok "shellcheck -S warning '$LIB_FILE' '$BIN_0G'" "shellcheck -S warning passes on lib/termux_ui.sh and bin/0g"
else
  echo "• SKIP: shellcheck not installed"
fi

# 2. Template Validation
for f in \
  "github-dark.colors.properties" \
  "amoled.colors.properties" \
  "termux.properties" \
  "inputrc" \
  "bashrc.snippet"; do
  assert_ok "[ -f '$TPL_DIR/$f' ]" "Template exists: $f"
done

# Validate color palettes via qjs
assert_ok "qjs --std -e '
function checkTheme(path, expectedBg, expectedFg, expectedCursor) {
  const txt = std.loadFile(path);
  if (!txt) throw new Error(\"Missing \" + path);
  const map = {};
  for (const line of txt.split(/\\r?\\n/)) {
    const t = line.trim();
    if (!t || t.startsWith(\"#\")) continue;
    const eq = t.indexOf(\"=\");
    if (eq < 0) continue;
    map[t.slice(0, eq).trim()] = t.slice(eq + 1).trim();
  }
  if (map.background !== expectedBg) throw new Error(path + \" bg=\" + map.background);
  if (expectedFg && map.foreground !== expectedFg) throw new Error(path + \" fg=\" + map.foreground);
  if (expectedCursor && map.cursor !== expectedCursor) throw new Error(path + \" cursor=\" + map.cursor);
  const hexRe = /^#[0-9a-fA-F]{6}$/;
  for (const k of [\"background\", \"foreground\", \"cursor\"]) {
    if (!hexRe.test(map[k] || \"\")) throw new Error(path + \" invalid \" + k);
  }
  for (let i = 0; i < 16; i++) {
    const k = \"color\" + i;
    if (!hexRe.test(map[k] || \"\")) throw new Error(path + \" invalid \" + k);
  }
}
checkTheme(\"$TPL_DIR/github-dark.colors.properties\", \"#0d1117\", \"#c9d1d9\", \"#58a6ff\");
checkTheme(\"$TPL_DIR/amoled.colors.properties\", \"#000000\", null, null);
'" "Color templates pass strict #RRGGBB and theme validation"

# Validate termux.properties properties & extra-keys JSON
assert_ok "grep -qE '^use-black-ui[[:space:]]*=[[:space:]]*true' '$TPL_DIR/termux.properties'" "termux.properties enables use-black-ui = true"
assert_ok "grep -qE '^terminal-cursor-style[[:space:]]*=[[:space:]]*bar' '$TPL_DIR/termux.properties'" "termux.properties sets terminal-cursor-style = bar"
assert_ok "grep -qE '^terminal-cursor-blink-rate[[:space:]]*=[[:space:]]*0' '$TPL_DIR/termux.properties'" "termux.properties sets terminal-cursor-blink-rate = 0"
assert_ok "grep -qE '^bell-character[[:space:]]*=[[:space:]]*ignore' '$TPL_DIR/termux.properties'" "termux.properties sets bell-character = ignore"
assert_ok "grep -qE '^terminal-transcript-rows[[:space:]]*=[[:space:]]*5000' '$TPL_DIR/termux.properties'" "termux.properties sets terminal-transcript-rows = 5000"
assert_ok "grep -qE '^terminal-margin-horizontal[[:space:]]*=[[:space:]]*4' '$TPL_DIR/termux.properties'" "termux.properties sets terminal-margin-horizontal = 4"
assert_ok "grep -qE '^terminal-margin-vertical[[:space:]]*=[[:space:]]*2' '$TPL_DIR/termux.properties'" "termux.properties sets terminal-margin-vertical = 2"

assert_ok "qjs --std -e '
const raw = std.loadFile(\"$TPL_DIR/termux.properties\");
const joined = raw.replace(/\\\\\\r?\\n[ \\t]*/g, \"\");
const m = joined.match(/^extra-keys\\s*=\\s*(.+)$/m);
if (!m) throw new Error(\"Missing extra-keys\");
const arr = JSON.parse(m[1]);
if (!Array.isArray(arr) || arr.length !== 2) throw new Error(\"Expected 2 rows\");
const serialized = JSON.stringify(arr);
for (const token of [\"agy\", \"0g system card\", \"0g web open\", \"0g ai ask \"]) {
  if (!serialized.includes(token)) throw new Error(\"Missing macro: \" + token);
}
'" "termux.properties extra-keys parses as 2-row JSON with required ZeroG macros"

# Validate inputrc & zero-fork bashrc.snippet
assert_ok "grep -q 'completion-ignore-case on' '$TPL_DIR/inputrc' && grep -q 'show-all-if-ambiguous on' '$TPL_DIR/inputrc' && grep -q 'colored-stats on' '$TPL_DIR/inputrc' && grep -q 'bell-style none' '$TPL_DIR/inputrc' && grep -q 'history-search-backward' '$TPL_DIR/inputrc' && grep -q 'history-search-forward' '$TPL_DIR/inputrc'" "inputrc configures completion, stats, bell-style, and arrow history search"
assert_ok "! grep -Fq '\$(' '$TPL_DIR/bashrc.snippet' && ! grep -Fq '\`' '$TPL_DIR/bashrc.snippet'" "bashrc.snippet contains zero command substitutions (0 forks per prompt)"

# 3. Isolated Sandbox CLI Tests
umask 077
TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
SANDBOX="$(mktemp -d "$TMP_BASE/zerog_ui_test.XXXXXX")"
MOCK_BIN="$SANDBOX/mock_bin"
FAKE_HOME="$SANDBOX/home"
RELOAD_LOG="$SANDBOX/reload.log"
mkdir -p "$MOCK_BIN" "$FAKE_HOME/.termux"
ln -s "$TASKMGR_DIR" "$FAKE_HOME/taskmgr"

trap 'rm -rf "$SANDBOX"' EXIT

cat << EOF > "$MOCK_BIN/termux-reload-settings"
#!/data/data/com.termux/files/usr/bin/bash
echo "reloaded" >> "$RELOAD_LOG"
EOF
chmod 700 "$MOCK_BIN/termux-reload-settings"

cat << 'EOF' > "$FAKE_HOME/.termux/termux.properties"
# original properties
bell-character = vibrate
EOF

cat << 'EOF' > "$FAKE_HOME/.bashrc"
# original bashrc
export MY_TEST_VAR="keep_me"
EOF

# 3a. Apply in sandbox
HOME="$FAKE_HOME" PATH="$MOCK_BIN:$PATH" "$BIN_0G" system ui apply --theme=github-dark --skip-font >/dev/null
assert_ok "[ -f '$FAKE_HOME/.config/zerog/termux_backup/latest' ]" "Backup latest pointer created"
BACKUP_DIR="$(cat "$FAKE_HOME/.config/zerog/termux_backup/latest" 2>/dev/null || true)"
assert_ok "[ -n '$BACKUP_DIR' ] && [ -d '$BACKUP_DIR' ] && [ -f '$BACKUP_DIR/termux.properties' ] && [ -f '$BACKUP_DIR/bashrc' ]" "Timestamped backup preserves original files"
assert_ok "[ -f '$FAKE_HOME/.termux/colors.properties' ] && [ -f '$FAKE_HOME/.termux/termux.properties' ] && [ -f '$FAKE_HOME/.inputrc' ] && [ -f '$FAKE_HOME/.hushlogin' ]" "Installed termux configs, inputrc, and hushlogin"
assert_ok "[ \"\$(cat '$FAKE_HOME/.config/zerog/ui_theme')\" = 'github-dark' ]" "ui_theme set to github-dark"

for sc in agy-chat.sh zerog-card.sh zerog-web.sh zerog-eco.sh; do
  assert_ok "[ -x '$FAKE_HOME/.shortcuts/$sc' ]" "Shortcut executable exists: $sc"
done

assert_ok "grep -q 'MY_TEST_VAR=\"keep_me\"' '$FAKE_HOME/.bashrc'" "Original .bashrc content preserved"
assert_ok "[ \"\$(grep -c '^# >>> ZEROG_UI_START >>>$' '$FAKE_HOME/.bashrc')\" -eq 1 ]" "Managed ZEROG_UI block added once"

# Non-interactive bashrc silence check
NONINT_OUT="$(HOME="$FAKE_HOME" bash -c 'source "$HOME/.bashrc"; printf "OK\n"')"
assert_ok "[ \"\$NONINT_OUT\" = 'OK' ]" "Non-interactive .bashrc produces strictly OK with zero noise"

# Reload hook called
assert_ok "[ -s '$RELOAD_LOG' ]" "termux-reload-settings invoked on apply"

# 3b. Theme switching
HOME="$FAKE_HOME" PATH="$MOCK_BIN:$PATH" "$BIN_0G" system ui theme amoled >/dev/null
assert_ok "grep -q '^background=#000000' '$FAKE_HOME/.termux/colors.properties' && [ \"\$(cat '$FAKE_HOME/.config/zerog/ui_theme')\" = 'amoled' ]" "Theme switch to amoled updates colors and state"
assert_ok "grep -q 'terminal-transcript-rows = 5000' '$FAKE_HOME/.termux/termux.properties'" "Theme switch preserves termux.properties"

HOME="$FAKE_HOME" PATH="$MOCK_BIN:$PATH" "$BIN_0G" system ui theme github-dark >/dev/null
assert_ok "grep -q '^background=#0d1117' '$FAKE_HOME/.termux/colors.properties'" "Theme switch back to github-dark works"

# 3c. Status text & json
STATUS_TXT="$(HOME="$FAKE_HOME" "$BIN_0G" system ui status)"
assert_ok "echo \"\$STATUS_TXT\" | grep -q 'github-dark'" "ui status text shows active theme"

STATUS_JSON="$(HOME="$FAKE_HOME" "$BIN_0G" system ui status --format=json)"
assert_ok "echo \"\$STATUS_JSON\" | qjs --std -e '
const d = JSON.parse(std.in.readAsString());
for (const k of [\"theme\", \"colors_installed\", \"properties_installed\", \"font_installed\", \"bashrc_managed\", \"shortcuts_count\"]) {
  if (!(k in d)) throw new Error(\"Missing key: \" + k);
}
if (d.theme !== \"github-dark\" || d.shortcuts_count !== 4 || d.bashrc_managed !== true) {
  throw new Error(\"Unexpected status values: \" + JSON.stringify(d));
}
'" "ui status --format=json returns valid JSON with expected fields"

# 3d. Restore
HOME="$FAKE_HOME" PATH="$MOCK_BIN:$PATH" "$BIN_0G" system ui restore >/dev/null
assert_ok "grep -q 'bell-character = vibrate' '$FAKE_HOME/.termux/termux.properties' && ! grep -q 'ZEROG_UI_START' '$FAKE_HOME/.bashrc'" "ui restore restores original termux.properties and .bashrc"

# 3e. Re-apply idempotency check
HOME="$FAKE_HOME" PATH="$MOCK_BIN:$PATH" "$BIN_0G" system ui apply --theme=github-dark --skip-font >/dev/null
HOME="$FAKE_HOME" PATH="$MOCK_BIN:$PATH" "$BIN_0G" system ui apply --theme=github-dark --skip-font >/dev/null
assert_ok "[ \"\$(grep -c '^# >>> ZEROG_UI_START >>>$' '$FAKE_HOME/.bashrc')\" -eq 1 ]" "Re-running apply is idempotent for .bashrc"

# 3e. Negative security tests
set +e
HOME="$FAKE_HOME" "$BIN_0G" system ui theme ../etc/passwd >/dev/null 2>&1
RC_TRAV=$?
HOME="$FAKE_HOME" "$BIN_0G" system ui apply --theme=--bad >/dev/null 2>&1
RC_INJ=$?
set -e
assert_ok "[ '$RC_TRAV' -eq 2 ] && [ '$RC_INJ' -eq 2 ]" "Path traversal and option-injection themes exit with code 2"

# 3f. Font SHA-256 verification helper test
FONT_TEST_FILE="$SANDBOX/test_font.ttf"
printf 'fake-font-payload' > "$FONT_TEST_FILE"
GOOD_SHA="$(sha256sum "$FONT_TEST_FILE" | awk '{print $1}')"
assert_ok "bash -c 'source \"$LIB_FILE\"; termux_ui_verify_font_sha256 \"$FONT_TEST_FILE\" \"$GOOD_SHA\"'" "Font SHA-256 verification passes on matching digest"
assert_ok "! bash -c 'source \"$LIB_FILE\"; termux_ui_verify_font_sha256 \"$FONT_TEST_FILE\" \"0000000000000000000000000000000000000000000000000000000000000000\"' 2>/dev/null && [ ! -f '$FONT_TEST_FILE' ]" "Font SHA-256 verification fails closed and deletes mismatched file"

echo "------------------------------------------------------------"
echo "ZeroG Termux UI Tests: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"

[ "$FAIL" -eq 0 ] || exit 1
