# Local LLM v2 Blueprint (`0g ai` / `microagy`) — Daemon, KV-Slots & Constrained ReAct

> **Specification Status:** **Implemented v2 Architecture** ([local_llm_v2.requirements.json](local_llm_v2.requirements.json), tracked alongside [requirements.json](requirements.json) `tm-10`..`tm-13`), preserving v1 fallback (`LLM_DAEMON=0` / [local_ai_agent.cs.md](local_ai_agent.cs.md)).

Architecture implemented for the on-device Termux local LLM subsystem on POCO X4 Pro 5G (Snapdragon 695 SM6375, Kryo Gold `CPU 6,7`, ~`2.51 GiB` available RAM budget): resident `llama-server` daemon (`--swa-full`, `q8_0` KV) over private `0700` Unix-socket IPC, disk `.slot` save/restore (`kb-<shard>.bin`), supervised `models.ini` preset routing (`llm_router.js`), and ordered `react_action.gbnf` constrained ReAct tool calling.

## Verified Telemetry: v1 Baseline vs v2 Implemented

- **`0g ai ask`:** `5,271 ms` cold `llama-completion` (`v1`) → **`3,326 ms`** cold-daemon `.slot` disk restore (`kb-zerog.bin`, `~14.4 ms` UFS restore) and **`2,555 ms`** hot-RAM `Slot 0` hit (`v2`, `--swa-full` `925,888 kB` RSS).
- **`0g ai agent` / `poco_local_ai(action: "agent")`:** `141 s` with format breaks & wildcard `READ .../llama*` (`v1`) → **`113.2 s` CLI / `106.0 s` MCP** (`v2`), **100% valid ordered JSON `WRITE` + file creation** via `react_action.gbnf`.
- **Empirical Termux `llama-server` Constraints:** Built binary lacks router subprocess support (`subprocess is not enabled`) so `llm_router.js` + `supervisor.sh` manages `fast-1b` preset switching (`models-max=1`), and `oneOf` in `json_schema` drops fields so ordered `react_action.gbnf` is used at inference time.

## Accepts & Target Interfaces

- **`0g ai daemon start|stop|status|slots|bench`** — Supervised daemon lifecycle (`supervisor.sh`) bound to a private `0700` Unix domain socket (`$TMPDIR/zerog-llm/llama.sock`) with `--sleep-idle-seconds 300` and `0g system eco` auto-shutdown.
- **`0g ai decide QUESTION [--hybrid|--cloud|--local-only] [--json]`** — Three-tier hybrid decision engine ([llm_hybrid.sh](../lib/llm_hybrid.sh) + [llm_router.js](../lib/llm_router.js)): when `GEMINI_API_KEY` or `~/.config/zerog/gemini_api_key` (`0600`) is configured, `gemini-decision-1` (`v1beta/decisions`, `0` output tokens via mode-`0600` `curl -K`) optionally pre-routes `local_kb` (exact shard) vs direct `cloud_answer`; otherwise tries local Gemma-3-1B first (`0` cloud calls on confident answers) and escalates low-confidence/heavy tasks to isolated non-interactive `agy --print` JSON with offline fallback.
- **`0g ai triage [INPUT] [--apply] [--json]` & `0g ai key`** — Fixed `v1beta/decisions` (`questions` + `choice`/`score` `criteria`) CPU/thermal triage (`ignore` | `throttle_eco` -> safe `0g system eco` | `kill_process` -> safe PID review without root/SELinux violations) with deterministic local heuristic fallback offline, plus mode-`0600` key storage blocked by `is_sensitive_path` / `*api_key*`.
- **`poco_local_ai` (`poco-mcp/server.js`)** — Connects to warm daemon for `ask`, `decide`, `triage`, and multi-step `agent` execution and exports live slot/hybrid telemetry.

## Architecture

```mermaid
flowchart TD
    Clients["0g ai / agy-smart / poco_local_ai"] --> Router["llm_client + Complexity/Preset Router"]
    Router --> Guard{"OOM & flock Guard (/proc/meminfo)"}
    Guard -->|"Warm Socket"| UDS["$TMPDIR/zerog-llm/llama.sock (0700)"]
    Guard -->|"LLM_DAEMON=0 Fallback"| Cold["llama-completion (CPU 6,7)"]
    UDS --> Server["llama-server Router Daemon (supervisor PGID)"]
    Server -->|"id_slot=0 (KB), id_slot=1 (ReAct/Chat)"| KV["KV Unified Pool (-ctk q8_0 -ctv q8_0 --cache-reuse 64)"]
    Server -->|"json_schema / GBNF"| ToolVal["Pre-Exec Validator (Glob Rejector + Role RO Sandbox)"]
    ToolVal --> Sandbox["RUN / READ / WRITE / FINISH"]
```

## Constrained Tool-Calling & Security Contracts

- **JSON Schema + GBNF Action Envelope:** Replaces brittle space-split parsing (`WRITE <path> <text>`) and regex scraping with `{thought, action, command?, path?, content?, summary?}` enforced at token sampling time via `json_schema` (or GBNF fallback).
- **Pre-Execution Glob & Read-Only Guards:** Rejects wildcard characters (`*?[]`) in `READ` paths cleanly inside an immediate local `OBSERVATION` without wasting a model inference step, preserves `normalize_agent_path()` + `is_sensitive_path()` + `is_dangerous_cmd()`, and blocks mutating shell redirections for `researcher` and `auditor`.
- **Single-Flight OOM & Process Protection:** Enforces `flock` exclusion and `/proc/meminfo` `MemAvailable` preflight (`>= 1350 MB` for the active `fast-1b` `gemma-3-1b-it-Q4_K_M.gguf` preset; `--models-max 1` with no extra GGUF required), pins threads strictly to Kryo Gold (`-Cr 6-7 --cpu-strict 1 -t 2 -tb 2`), and keeps total Phantom child processes well below `32`.

## Target Spindle Requirements & Phased TDD Plan

- **Formal Planned Contract:** [local_llm_v2.requirements.json](local_llm_v2.requirements.json) (`llm2-01` .. `llm2-10`, `status: "planned"`).
- **TDD Phases (Strict Test-First):**
  1. **Phase 0:** QuickJS/Node mock Unix-socket server stub (`mock_llama_server.js`) for sub-second unit runs.
  2. **Phase 1 (`test_llm_daemon_v2.sh`):** Unix socket permissions, `MemAvailable` OOM guard, `flock` exclusion, `--sleep-idle-seconds`, `0g system eco` cleanup.
  3. **Phase 2 (`test_llm_router_v2.sh`):** `id_slot` pinning (`ask` vs `agent`/`chat`), persistent chat turn history, `models.ini` preset router (`--models-max 1`), cold `llama-completion` fallback.
  4. **Phase 3 (`test_llm_react_v2.sh`):** `react_action.schema.json` & `.gbnf` constrained output, multiline `WRITE`, `READ` glob rejection + self-repair observation, Read-Only & `is_sensitive_path` regression tests.
  5. **Phase 4 (`test_llm_e2e_v2.sh`):** `poco_local_ai`, `agy-smart`, `agent-viewer` `taskmgr.json` telemetry, backward-compatibility pass (`test_microagy.sh`, `test_microagy_agent.sh`, `test_failover_hardcore.sh`), and hardware latency verification.
