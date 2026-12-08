#!/data/data/com.termux/files/usr/bin/bash
# install.sh — Adaptive One-Line Installer for ZeroG (0g / zerog-termux) on Android Termux
# Supports both local execution (`bash install.sh`) and remote (`curl -fsSL .../install.sh | bash`)
set -e

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
TMP_DIR="${TMPDIR:-$PREFIX/tmp}"
mkdir -p "$TMP_DIR"

echo "╭──────────────────────────────────────────────────────╮"
echo "│  🚀 Installing ZeroG (0g) — Mobile AI Agent Station  │"
echo "╰──────────────────────────────────────────────────────╯"

# 0. Ensure lightweight C runtime dependencies are present in Termux
for bin_check in "qjs:quickjs-ng" "darkhttpd:darkhttpd" "curl:curl"; do
  bin_name="${bin_check%%:*}"
  pkg_name="${bin_check#*:}"
  if ! command -v "$bin_name" >/dev/null 2>&1; then
    echo "• Installing required Termux package: $pkg_name..."
    DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" install "$pkg_name" || \
    DEBIAN_FRONTEND=noninteractive apt-get -y install quickjs || true
  fi
done

# 0b. Bootstrap repository if launched via `curl -fsSL ... | bash`
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || echo "$TMP_DIR")"
if [ -f "$SCRIPT_DIR/core/device-probe.sh" ] && [ -f "$SCRIPT_DIR/bin/0g" ]; then
  REPO_DIR="$SCRIPT_DIR"
else
  echo "• Downloading ZeroG distribution tarball from GitHub (Zero-Git mode)..."
  REPO_DIR="$HOME/zerog-termux"
  mkdir -p "$REPO_DIR"
  curl -fsSL "https://api.github.com/repos/LexGridnev/zerog-termux/tarball/main" | tar -xz -C "$REPO_DIR" --strip-components=1
fi

bash "$REPO_DIR/core/device-probe.sh"
echo ""

# 1. Install directories
mkdir -p "$HOME/taskmgr/bin" "$HOME/taskmgr/lib" "$HOME/taskmgr/share/microagy_kb" "$HOME/taskmgr/share/microagy_schemas" "$HOME/taskmgr/share/microagy_grammars" "$HOME/taskmgr/share/termux_ui" "$HOME/taskmgr/share/lora_kit" "$HOME/taskmgr/state/logs"
mkdir -p "$HOME/poco-mcp/bin" "$HOME/agent-viewer/bin" "$HOME/agent-viewer/libs"
mkdir -p "$HOME/.gemini/config" "$HOME/.config/zerog" "$HOME/.agents" "$HOME/.local/bin"

# 2. Copy core executables and libraries
cp -f "$REPO_DIR/bin/0g" "$HOME/taskmgr/bin/0g"
cp -f "$REPO_DIR/bin/agy-doctor" "$HOME/taskmgr/bin/agy-doctor"
cp -f "$REPO_DIR/bin/agy-smart" "$HOME/taskmgr/bin/agy-smart"
cp -f "$REPO_DIR/bin/microagy" "$HOME/taskmgr/bin/microagy"
cp -f "$REPO_DIR/bin/tm" "$HOME/taskmgr/bin/tm"
cp -f "$REPO_DIR/bin/agy-codespeak-export" "$HOME/taskmgr/bin/agy-codespeak-export"
cp -f "$REPO_DIR/bin/agy-codespeak-specs" "$HOME/taskmgr/bin/agy-codespeak-specs"
cp -f "$REPO_DIR/bin/agy-lora-dataset" "$HOME/taskmgr/bin/agy-lora-dataset"
cp -f "$REPO_DIR/bin/agy-lora-workflow" "$HOME/taskmgr/bin/agy-lora-workflow"
cp -f "$REPO_DIR/bin/tmd" "$HOME/agent-viewer/bin/tmd"
cp -f "$REPO_DIR/bin/poco-mcp" "$HOME/poco-mcp/bin/poco-mcp"
chmod +x "$HOME/taskmgr/bin/"* "$HOME/agent-viewer/bin/tmd" "$HOME/poco-mcp/bin/poco-mcp"

cp -f "$REPO_DIR/lib/"* "$HOME/taskmgr/lib/"
cp -f "$REPO_DIR/share/microagy_kb/"*.md "$HOME/taskmgr/share/microagy_kb/" 2>/dev/null || true
cp -f "$REPO_DIR/share/microagy_schemas/"* "$HOME/taskmgr/share/microagy_schemas/" 2>/dev/null || true
cp -f "$REPO_DIR/share/microagy_grammars/"* "$HOME/taskmgr/share/microagy_grammars/" 2>/dev/null || true
cp -f "$REPO_DIR/share/termux_ui/"* "$HOME/taskmgr/share/termux_ui/" 2>/dev/null || true
cp -f "$REPO_DIR/share/lora_kit/"* "$HOME/taskmgr/share/lora_kit/" 2>/dev/null || true
if [ ! -f "$HOME/.config/zerog/models.ini" ]; then
  umask 077
  cat << MODELS_EOF > "$HOME/.config/zerog/models.ini"
[fast-1b]
model = $HOME/.local/share/microagy/gemma-3-1b-it-Q4_K_M.gguf
ctx-size = 6144
parallel = 2
kv-unified-per-slot = 3072
sleep-idle-seconds = 300
min-mem-mb = 1350
MODELS_EOF
fi
cp -f "$REPO_DIR/mcp/server.js" "$HOME/poco-mcp/server.js"
cp -f "$REPO_DIR/viewer/index.html" "$HOME/agent-viewer/index.html"
cp -f "$REPO_DIR/viewer/manifest.json" "$HOME/agent-viewer/manifest.json"
cp -f "$REPO_DIR/viewer/sw.js" "$HOME/agent-viewer/sw.js"
cp -f "$REPO_DIR/viewer/icon.svg" "$HOME/agent-viewer/icon.svg"
cp -f "$REPO_DIR/viewer/hook.sh" "$HOME/agent-viewer/hook.sh"
cp -f "$REPO_DIR/viewer/update_meta.sh" "$HOME/agent-viewer/update_meta.sh"
chmod +x "$HOME/agent-viewer/hook.sh" "$HOME/agent-viewer/update_meta.sh" "$HOME/taskmgr/lib/hw_accel.sh"

# 3. Symlink CLI binaries into $PREFIX/bin
ln -sfn "$HOME/taskmgr/bin/0g" "$PREFIX/bin/0g"
ln -sfn "$HOME/taskmgr/bin/0g" "$PREFIX/bin/zerog"
ln -sfn "$HOME/taskmgr/bin/agy-doctor" "$PREFIX/bin/agy-doctor"
ln -sfn "$HOME/taskmgr/bin/agy-smart" "$PREFIX/bin/agy-smart"
ln -sfn "$HOME/taskmgr/bin/microagy" "$PREFIX/bin/microagy"
ln -sfn "$HOME/taskmgr/bin/tm" "$PREFIX/bin/tm"
ln -sfn "$HOME/taskmgr/bin/tm" "$PREFIX/bin/taskmgr"
ln -sfn "$HOME/taskmgr/bin/agy-codespeak-export" "$PREFIX/bin/agy-codespeak-export"
ln -sfn "$HOME/taskmgr/bin/agy-codespeak-specs" "$PREFIX/bin/agy-codespeak-specs"
ln -sfn "$HOME/taskmgr/bin/agy-lora-dataset" "$PREFIX/bin/agy-lora-dataset"
ln -sfn "$HOME/taskmgr/bin/agy-lora-workflow" "$PREFIX/bin/agy-lora-workflow"
ln -sfn "$HOME/agent-viewer/bin/tmd" "$PREFIX/bin/tmd"
ln -sfn "$HOME/agent-viewer/bin/tmd" "$PREFIX/bin/md"
ln -sfn "$HOME/poco-mcp/bin/poco-mcp" "$PREFIX/bin/poco-mcp"
ln -sfn "$HOME/poco-mcp/bin/poco-mcp" "$PREFIX/bin/zerog-mcp"

# 4. Download marked.min.js and mermaid.min.js with pinned versions and SHA-256 verification
MARKED_SHA256="3e7e7d7feb3e5d58cb6c804f68ab5c24cc7e5eb6270fd6e5cbb9124739217d0c"
MERMAID_SHA256="8d607d7ef1d077a8aa202e18e62212bfa992c68bfeabc5cf45d51a128fe6675d"

if [ ! -f "$HOME/agent-viewer/libs/marked.min.js" ]; then
  echo "• Downloading marked.min.js (pinned v15.0.7) for offline PWA..."
  curl -fsSL "https://cdn.jsdelivr.net/npm/marked@15.0.7/marked.min.js" -o "$HOME/agent-viewer/libs/marked.min.js"
  if ! echo "$MARKED_SHA256  $HOME/agent-viewer/libs/marked.min.js" | sha256sum -c - >/dev/null 2>&1; then
    echo "Error: SHA-256 verification failed for marked.min.js!" >&2
    rm -f "$HOME/agent-viewer/libs/marked.min.js"
    exit 1
  fi
fi
if [ ! -f "$HOME/agent-viewer/libs/mermaid.min.js" ]; then
  echo "• Downloading mermaid.min.js (pinned v11.4.1) for offline PWA..."
  curl -fsSL "https://cdn.jsdelivr.net/npm/mermaid@11.4.1/dist/mermaid.min.js" -o "$HOME/agent-viewer/libs/mermaid.min.js"
  if ! echo "$MERMAID_SHA256  $HOME/agent-viewer/libs/mermaid.min.js" | sha256sum -c - >/dev/null 2>&1; then
    echo "Error: SHA-256 verification failed for mermaid.min.js!" >&2
    rm -f "$HOME/agent-viewer/libs/mermaid.min.js"
    exit 1
  fi
fi

# 5. Register MCP server in ~/.gemini/config/mcp_config.json if not present
if [ ! -s "$HOME/.gemini/config/mcp_config.json" ]; then
  cat << EOF > "$HOME/.gemini/config/mcp_config.json"
{
  "mcpServers": {
    "poco-mcp": {
      "command": "$HOME/poco-mcp/bin/poco-mcp",
      "args": [],
      "env": {
        "HOME": "$HOME",
        "PREFIX": "$PREFIX",
        "TMPDIR": "$PREFIX/tmp"
      }
    }
  }
}
EOF
fi

# 6. Run initial repair & telemetry sync
"$HOME/taskmgr/bin/agy-doctor" fix
"$HOME/agent-viewer/update_meta.sh" >/dev/null 2>&1 || true

# 7. Apply Termux UI design & shell ergonomics unless skipped
if [ "${ZEROG_SKIP_UI:-0}" != "1" ]; then
  "$HOME/taskmgr/bin/0g" system ui apply --theme="${ZEROG_THEME:-github-dark}" || true
fi

echo ""
echo "✅ ZeroG (0g v2.0) installed! Run '0g system card', '0g system boost', '0g system status', or '0g ai status' to begin."
