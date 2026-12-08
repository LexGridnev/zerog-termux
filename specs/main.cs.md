# zerog-termux — Adaptive Zero-Bloat Termux Installer & Distribution (`0g`)

One-line installer and self-contained open-source distribution packaging the ZeroG (`0g`) CLI runtime, QuickJS MCP server, offline PWA Control Center, local Gemma-3-1B agent, and TDD verification harness for non-rooted Android Termux devices without `git` or `python`.

## CodeSpeak Telemetry Snapshot

- **Indexed Sessions:** 3 (`45` messages, `12` user messages, `18` edit calls, `50` output tokens)
- **Code Coverage (`vibenessPercent`):** `7%` (`2 / 28` files modified during CodeSpeak-tracked sync turns)
- **Top Session Keywords:** `review`, `codespeak`

## Accepts & Entrypoints

- **Local execution:** `bash ~/zerog-termux/install.sh`
- **Hardware profiler:** `bash ~/zerog-termux/core/device-probe.sh [--json]`
- **Test runner:** `bash ~/zerog-termux/tests/test_zerog_distro.sh`

## Architecture

```mermaid
flowchart LR
    Installer["install.sh"] --> Probe["core/device-probe.sh (OEM + Phantom Limit)"]
    Installer --> Pkgs["pkg: quickjs-ng, darkhttpd, curl"]
    Installer --> SHA["Strict SHA-256 CDN Libs (marked, mermaid)"]
    Installer --> Deploy["Copy bin/, lib/, mcp/, viewer/, kb/ -> $HOME"]
    Deploy --> Symlinks["$PREFIX/bin/{0g,zerog,md,tmd,poco-mcp,agy-*}"]
    Deploy --> Fix["agy-doctor fix & update_meta.sh"]
```

## Functional & Security Requirements

- **Adaptive OEM & Hardware Probing:** `core/device-probe.sh` detects manufacturer, model, Android API level (`PHANTOM_LIMIT=32` when SDK >= 31), OEM skin (`HyperOS`, `MIUI`, `OneUI`, `ColorOS`, stock), CPU arch, and `/proc/meminfo` RAM total, supporting both text and `--json` output.
- **Zero-Git Distribution Installation:** Installs lightweight C/Termux packages (`quickjs-ng`, `darkhttpd`, `curl`), mirrors all runtime assets to `$HOME`, wires `$PREFIX/bin` symlinks (`0g`, `zerog`, `md`, `poco-mcp`, `agy-doctor`, `agy-smart`, `agy-codespeak-export`, `agy-codespeak-specs`), and triggers `agy-doctor fix` + `update_meta.sh`.
- **Strict CDN Supply-Chain Integrity:** Verifies downloaded `marked.min.js` (`v15.0.7`) and `mermaid.min.js` (`v11.4.1`) against pinned SHA-256 checksums and aborts installation on mismatch.
- **Mandatory Security & CodeSpeak Parity:** `tests/test_zerog_distro.sh` asserts viewer XSS escaping, `isSafeLocalFile`, no directory symlinks (`brain`, `cli-logs`, `skills`), `redactSecrets` / `isSensitivePath` in `agy-codespeak-export`, `setsid` / `</dev/null` in `supervisor.sh`, and CodeSpeak integration wiring.
- **No Unsolicited Remote Push:** Distribution files sync strictly locally inside `$HOME/zerog-termux`; GitHub pushes occur only upon explicit user instruction.

## Testing & Verification

```bash
bash ~/zerog-termux/tests/test_zerog_distro.sh
```
