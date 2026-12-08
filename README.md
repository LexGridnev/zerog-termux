# 🚀 ZeroG v2.0 (`0g` / `zerog-termux`)

**Zero Gravity. Zero Bloat. 5.17x Hardware-Accelerated Runtime, 3.1 MB QuickJS MCP Server, Hybrid Local Gemma-3-1B AI + LoRA Pipeline & Offline PWA Control Center for Google Antigravity CLI (`agy`) on Android Termux.**

[![Release](https://img.shields.io/badge/Release-v2.0.0-00e676?style=flat-square)](https://github.com/LexGridnev/zerog-termux/releases)
[![Platform](https://img.shields.io/badge/Platform-Android%2011--16%20(Termux)-3fb950?style=flat-square)](#)
[![Runtime](https://img.shields.io/badge/Runtime-QuickJS--ng%20%2B%20POSIX%20Shell-58a6ff?style=flat-square)](#)
[![HW Boost](https://img.shields.io/badge/Kryo%20Gold%20Boost-5.17x%20Faster-ff9100?style=flat-square)](#)
[![Memory](https://img.shields.io/badge/MCP%20Footprint-3.1%20MB%20RAM-8957e5?style=flat-square)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg?style=flat-square)](LICENSE)

---

## ⚡ Why ZeroG?

Modern AI coding agents assume a 64 GB desktop workstation and spawn heavy **Node.js** or **Python** MCP servers consuming **500–800 MB of RAM** and dozens of child processes.

On **Android 12–16 (Xiaomi HyperOS, MIUI, Samsung OneUI, Pixel UI, ColorOS)** inside Termux without root, that desktop stack crashes or throttles within minutes:
1. **👻 Android Phantom Process Killer:** Enforces a strict ceiling of **32 concurrent child processes** per UID (`SIGKILL`).
2. **🐢 big.LITTLE Background CPU Throttling:** Mobile OS schedulers push terminal background tasks onto slow In-Order efficiency cores (`Cortex-A55`), making JSON parsing, search, and MCP calls **5x slower**.
3. **🛠️ Broken `/usr/local/bin/language_server_shim`:** `agy`'s `agentapi` wrapper fails on Termux (`$PREFIX` is `/data/data/com.termux/files/usr`) and gets overwritten on every CLI self-update.
4. **☁️ Offline / Quota Lockouts:** Cloud AI sessions fail completely when Wi-Fi sleeps or API quotas hit `429 RESOURCE_EXHAUSTED`.

**ZeroG v2.0** solves all four with a unified **3-command standard** (`agy`, `0g`, `md`), a **3.15 MB RAM native QuickJS MCP server (9 tools + 3 live resources)**, **automatic Kryo Gold / Prime CPU core pinning (`5.17x` measured speedup)**, a **local offline Gemma-3-1B-IT assistant with KV-cache daemon, ReAct agents & LoRA kit**, a **touch-first Termux UI**, a **NotebookLM Bridge**, and an **Offline Standalone PWA Control Center**.

---

## 📊 Real-World Benchmarks (Measured on Snapdragon 695 / Android Termux)

| Metric | Standard Node.js / Python MCP Stack | 🚀 **ZeroG v2.0 (`0g`) Native Stack** | Improvement |
| :--- | :---: | :---: | :---: |
| **MCP Server RAM (RSS)** | ~480 MB | **3.15 MB** (`qjs -m`) | **150x lighter** |
| **MCP Cold Start Time** | ~450 ms | **3 ms** | **150x faster** |
| **10M INT8 Vector / JSON Ops** | `1989 ms` (throttled to Cortex-A55 Silver) | **`385 ms` (`0g boost` pinned to Cortex-A78 Gold)** | **5.17x faster** |
| **Phantom Process Slots Used** | 12–18 / 32 slots | **1 / 32 slots** | **Safe from SIGKILL** |
| **Toolchain Disk Bloat** | ~950 MB (`node` + `python` + `git`) | **< 2 MB** (`quickjs-ng` + `curl` + `darkhttpd`) | **Zero Bloat** |

---

## 🏗️ Architecture (v2.0)

```mermaid
flowchart TD
    User["📱 Android User (Termux UI + Touch Extra Keys + Termux:Widget)"]
    CLI["⚡ Unified CLI: 0g v2.0 (ai, system, process, task, web, adb, github, nlm)"]

    subgraph Core["Zero-Bloat Engine (QuickJS-ng • POSIX Shell • curl -K 0600)"]
        Probe["🔍 Adaptive OEM Profiler (core/device-probe.sh)"]
        Boost["🏎️ big.LITTLE Kryo Gold Accelerator (lib/hw_accel.sh • 5.17x)"]
        Doctor["🩺 Self-Healing Doctor (agy-doctor + termux_ui.sh)"]
        GH["🐙 Zero-Git GitHub Client (lib/gh_client.js)"]
        NLM["📓 NotebookLM & GDrive Bridge (lib/nlm_client.js)"]
    end

    subgraph LocalAI["Offline AI Engine (Gemma-3-1B-IT on CPU 6,7)"]
        Smart["🛡️ agy-smart (Auto-Fallback on Offline / 429 Quota)"]
        Daemon["🧠 KV-Cache Daemon + 6 Sharded KBs + ReAct Agents"]
        LoRA["🧪 LoRA + imatrix Colab/rclone Pipeline (share/lora_kit)"]
    end

    subgraph Agent["Google Antigravity CLI Integration"]
        AGY["🤖 agy (Cloud AI + Local Hybrid Fallback)"]
        MCP["🔌 Native QuickJS MCP Server (9 Tools • 3.1 MB RAM • 3ms)"]
    end

    subgraph Views["Dual Viewers & Specs"]
        MD["📄 md FILE.md (Terminal Markdown + Mermaid)"]
        PWA["🌐 0g web open (:8080 Offline PWA + CodeSpeak Specs)"]
    end

    User --> CLI
    User --> AGY
    User --> MD
    CLI --> Probe
    CLI --> Boost
    CLI --> Doctor
    CLI --> GH
    CLI --> NLM
    CLI --> Daemon
    Daemon --> LoRA
    AGY <--> Smart
    Smart --> Daemon
    AGY <-->|"JSON-RPC 2.0 (stdio)"| MCP
    MCP --> Daemon
    MCP --> NLM
    MCP --> PWA
```

---

## 🚀 One-Line Install in Termux

No `git`, `nodejs`, or `python` required. Run directly in Termux:

```bash
curl -fsSL https://raw.githubusercontent.com/LexGridnev/zerog-termux/main/install.sh | bash
```

*(Pass `ZEROG_SKIP_UI=1` if you want to skip applying Termux colors/font/Extra Keys, or `ZEROG_THEME=amoled` for `#000000` AMOLED.)*

Verify your station and activate **Kryo Gold Hardware Boost**:

```bash
0g system card
0g system boost
0g system status
```

---

## 🔥 Key Features in v2.0

* **🧭 Unified 3-Command Standard:**
  * **`agy`** — Cloud AI chat with `agy-smart` automatic failover to local Gemma-3-1B on offline/429 quota (`--online` to force cloud).
  * **`0g`** — Google Cloud CLI-style grouped interface (`0g GROUP COMMAND [--flag=VALUE]`).
  * **`md FILE.md`** — Terminal Markdown & Mermaid viewer (`tmd`), paired with `0g web open [FILE.md]` for the `:8080` browser PWA.
* **🧠 Local Offline AI, KV-Cache Daemon, ReAct Agents & LoRA Kit (`0g ai`):**
  * **Gemma-3-1B-IT** pinned strictly to Kryo Gold performance cores (`CPU 6,7`) with `llama-server` KV-cached knowledge shards (`termux`, `zerog`, `device`, `software`, `adb`, `codespeak`).
  * Autonomous ReAct subagents (`general`, `researcher`, `sysadmin`, `coder`, `auditor`) constrained by GBNF grammar and `is_sensitive_path` sandbox rules.
  * Built-in **LoRA + imatrix dataset generator & Colab/rclone workflow** (`agy-lora-dataset`, `agy-lora-workflow`, `share/lora_kit/`).
* **🔌 Native QuickJS MCP Server (`poco-mcp` / `zerog-mcp`):**
  * Pure ES modules for `QuickJS-ng` (`qjs -m`) — **~3.15 MB RSS, 3 ms startup, 1 process**.
  * Exposes **9 MCP tools**: `poco_system_vitals`, `poco_doctor`, `poco_tasks`, `poco_processes`, `poco_brain_search`, `poco_viewer_sync`, `poco_hw_boost`, `poco_local_ai`, `poco_notebooklm` and **3 live MCP resources**.
* **🎨 Touch-First Termux Mobile Workstation UI (`0g system ui`):**
  * `github-dark` (`#0d1117`) and `amoled` (`#000000`) color presets, SHA-256 verified JetBrainsMono Nerd Font, 2-row Extra Keys with swipe-up ZeroG macros (`AGY`/`ASK`, `0G`/`WEB`), zero-fork 2-line portrait `PS1`, `~/.inputrc` prefix history search, and Termux:Widget one-tap shortcuts (`~/.shortcuts/`), with automatic backup & `restore`.
* **📓 NotebookLM & Google Drive Bridge (`0g nlm`):**
  * Pull specs/tasks and push secret-redacted reports to NotebookLM via `batchexecute` RPC or `rclone` Google Drive fallback (`gdrive_fallback`).
  * Automated cookie & token importer (`0g nlm auth --from-downloads --delete-source`, `--from-curl`, `--from-file`, `--from-clipboard`, `--open`) that extracts `SNlM0e` (`at`), `cfb2h` (`bl`), and `FdrFJe` (`f.sid`) automatically into `0600` `~/.config/zerog/nlm_auth.json`.
* **🏎️ `0g system boost` (`0g boost`) — Kryo Gold Core Pinning (`5.17x` Speedup):**
  * Inspects `/proc/cpuinfo` to separate weak In-Order cores (`Cortex-A53/A55`) from Out-of-Order performance cores (`Cortex-A76/A78/X1+`) and pins AI/MCP/GitHub workloads.
* **🐙 Zero-Git GitHub Client (`0g github`) & CodeSpeak Specs (`agy-codespeak-specs`):**
  * Full GitHub REST API lifecycle (`status`, `repos`, `create`, `push`, `topics`, `release`, `delete`) via `0600` `curl -K`, plus sanitized session export (`agy-codespeak-export`) and spec validation (`agy-codespeak-specs --validate`).
* **📲 Offline Standalone PWA Dashboard (`0g web open`):**
  * Served by `darkhttpd` strictly on `127.0.0.1:8080` with DOMPurify-grade `DOMParser` sanitization, strict Mermaid SVG sanitization, and live telemetry.

> 💡 **Want to permanently unlock Android's 32 Phantom Process limit without Root?** Pair ZeroG with our companion project [**ADB Manager MCP v2.0**](https://github.com/LexGridnev/adb-manager-mcp) (`0g adb unlock-phantom`).

---

## ⌨️ CLI Reference (`0g` v2.0)

| Command | Description |
| :--- | :--- |
| `0g ai ask\|chat\|exec\|agent\|spawn\|lora\|status` | Query local Gemma-3-1B, run ReAct subagents, manage KV daemon & LoRA workflow |
| `0g system status\|card\|boost\|eco\|doctor\|fix\|clean` | Telemetry, hardware passport, Kryo Gold `5.17x` boost, `agy-doctor` & cleanup |
| `0g system ui apply\|theme\|status\|restore` | Manage Termux UI (`github-dark`/`amoled`), Extra Keys, Nerd Font, `PS1` & shortcuts |
| `0g system security-audit` | Run Android / HyperOS & file-permission security audit |
| `0g process list\|top\|describe\|kill` | Live process monitor & Phantom Killer slot (`N/32`) tracker |
| `0g task run\|list\|logs\|stop\|restart\|delete` | Manage supervised detached background jobs |
| `0g web open [FILE.md]` | Open Offline PWA Control Center (`http://127.0.0.1:8080`) in browser |
| `0g adb connect\|unlock-phantom\|manager` | Wireless ADB & rootless 32-process limit unlock |
| `0g github status\|repos\|create\|push\|topics\|release` | Zero-git GitHub REST API workflow |
| `0g nlm auth\|status\|sources\|pull\|push` | NotebookLM Bridge with automated cookie/token import & `redactSecrets()` |
| `md FILE.md` | Render Markdown & Mermaid diagrams directly in terminal |

---

## 🇷🇺 Краткое описание на русском

**ZeroG v2.0 (`0g` / `zerog-termux`)** — сверхлёгкая рабочая станция и аппаратный ускоритель для **Google Antigravity CLI (`agy`)** на Android Termux без Root, без Node.js, без Python и без Git:
* **Единый стандарт из 3 команд:** `agy` (облачный ИИ с автопереключением на локальную модель при офлайне/квоте), `0g` (модульный CLI в стиле `gcloud`) и `md FILE.md` (просмотр отчётов и схем Mermaid в терминале, а `0g web open` — в браузере `:8080`).
* **Нативный MCP-сервер на QuickJS (`qjs -m`):** **9 инструментов** (включая `poco_local_ai` и `poco_notebooklm`), **3.15 МБ ОЗУ**, старт за **3 мс**, **1 слот** из лимита Android (32 процесса).
* **Локальная модель Gemma-3-1B + KV-демон + LoRA (`0g ai`):** инференс строго на производительных ядрах **Kryo Gold (CPU 6,7)** (`5.17x` ускорение `0g boost` / `0g system boost`), 6 разделов знаний, ReAct-агенты и обучение LoRA через Colab + `rclone`.
* **Дизайн Termux (`0g system ui`):** темы `github-dark` и `amoled`, двухрядная панель Extra Keys с макросами ZeroG, шрифт JetBrainsMono Nerd Font (SHA-256), `PS1` без форков и виджеты `Termux:Widget`.
* **NotebookLM Bridge (`0g nlm`) и GitHub без `git` (`0g github`):** автоимпорт cookie/токенов (`--from-downloads`, `--from-curl`), автоматическая очистка секретов перед отправкой (`redactSecrets()`) и безопасная работа с API через `curl -K` (`0600`).
* **Связка с [ADB Manager MCP v2.0](https://github.com/LexGridnev/adb-manager-mcp):** снятие лимита Android в 32 процесса без Root (`0g adb unlock-phantom`).

---

## 🧪 Testing (100% Test-Driven Development)

```bash
bash tests/test_zerog_distro.sh
bash tests/test_termux_ui.sh
bash tests/test_nlm_bridge.sh
```

## 📄 License

MIT © [LexGridnev](https://github.com/LexGridnev)
