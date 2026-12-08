# ZeroG Distribution — Unified Security Hardening & Low-Fork Runtime (`zerog-termux`)

Mirrored security controls, option-injection defenses, and low-fork mobile ARM optimizations bundled in the `zerog-termux` distribution (`bin/`, `lib/`, `mcp/`, `viewer/`).

## Security Controls

- **Unified Sensitive Path Guard (`lib/phone_sec.sh`, `bin/tm`, `bin/microagy`):** Centralizes `is_sensitive_path()` in `lib/phone_sec.sh` with `realpath -m --` symlink resolution, `~/` expansion, case-insensitive matching, and `..`/control-char rejection across both `0g web open` and ReAct `READ`/`WRITE`.
- **ReAct `RUN` & Read-Only Sandbox (`bin/microagy`):** Blocks shell access to secret/config files via `cmd_accesses_sensitive_path()` and prevents Read-Only (`researcher`, `auditor`) mutations via redirections, interpreters (`node`/`qjs`/`python`/`sh`), downloader write flags, `find -exec`, and command substitutions (`$(...)`, backticks).
- **MCP Option & Stdin Isolation (`mcp/server.js`):** Isolates child `stdin` with `</dev/null`, validates task names via `isValidTaskName()`, enforces `--` terminators before user arguments in all `tm` and `microagy` calls, and pins tool execution onto Kryo Gold (`CPU 6,7`).
- **GitHub Client Symlink & Credential Hygiene (`lib/gh_client.js`):** Pre-creates mode-`0600` curl configs cleaned up in `finally`, and enforces symlink-resolving `isSensitivePath()` across single-file `push`, directory `push`, and `release @filepath`.

## Performance & Diagnostics

- **Single-Pass Android & Process Probing:** `load_android_props()` reads all `getprop` values in one fork, `lib/procinfo.sh` runs single-pass `ps` in `filter_processes`/`sort_processes`, and `bin/agy-doctor` uses zero-IPC `check_hyperos_shield()` for read-only `status`/`json` plus fast `agy-doctor version` for `0g system card`.
- **SELinux-Honest Port Visibility (`lib/phone_sec.sh`):** Reports `open_ports_visibility: "selinux-restricted"` with local HTTP probes when `/proc/net/tcp` is restricted by Android SELinux.
