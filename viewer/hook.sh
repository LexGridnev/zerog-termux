#!/data/data/com.termux/files/usr/bin/bash
# Hook script for Antigravity CLI to link the latest report to agent-viewer

# Consume stdin if provided by agy hook runner without blocking
if [[ -p /dev/stdin ]]; then
  timeout 0.2 head -c 1500 >/dev/null 2>&1 || true
fi

VIEWER_DIR="$HOME/agent-viewer"

mkdir -p "$VIEWER_DIR"

# Run metadata generator for reports, logs, and CodeSpeak telemetry
if [ -x "$VIEWER_DIR/update_meta.sh" ]; then
  "$VIEWER_DIR/update_meta.sh" >/dev/null 2>&1 || true
fi

# Ensure agentapi shim stays healthy without forcing permanent wake-lock
if [ -f "$HOME/.gemini/antigravity-cli/bin/agentapi" ] && grep -q '^exec "/usr/local/bin/language_server_shim"' "$HOME/.gemini/antigravity-cli/bin/agentapi" 2>/dev/null; then
  "$HOME/taskmgr/bin/agy-doctor" fix >/dev/null 2>&1 || true
fi

# Output empty JSON for hook contract compliance
echo "{}"
