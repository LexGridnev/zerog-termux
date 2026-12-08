import * as std from "qjs:std";
import * as os from "qjs:os";

const HOME = (std.getenv("HOME") || "/data/data/com.termux/files/home").replace(/\/+$/, "");
const HOME_PREFIX = `${HOME}/`;

const EXCLUDE_DIRS = [
  ".git",
  "node_modules",
  "venv",
  ".venv",
  "__pycache__",
  ".cache",
  ".npm",
  ".gemini",
  ".claude",
  ".codespeak",
  ".config",
  ".ssh",
  ".gnupg",
  ".termux",
  "_specs"
];

const EXCLUDE_FILES = [
  ".env",
  ".env.*",
  "*secret*",
  "*token*",
  "*api_key*",
  "auth.json",
  "nlm_auth.json",
  "rclone.conf",
  "mcp_config.json",
  "settings.json",
  "*.pem",
  "*.key",
  "*.db",
  "*.db-wal",
  "*.db-shm",
  "*.db-journal",
  "*.sqlite*",
  "history.jsonl",
  "transcript*",
  ".bashrc",
  ".profile",
  ".bash_profile",
  ".bash_history",
  ".netrc",
  ".git-credentials",
  "id_rsa*",
  "id_ed25519*"
];

function shellEscape(arg) {
  return "'" + String(arg ?? "").replace(/'/g, "'\\''") + "'";
}

function safeSlice(str, maxLen) {
  const s = String(str ?? "");
  if (s.length <= maxLen) return s;
  let end = maxLen;
  if (end > 0) {
    const code = s.charCodeAt(end - 1);
    if (code >= 0xd800 && code <= 0xdbff) {
      end -= 1;
    }
  }
  return s.slice(0, end);
}

function sanitizeControlChars(text) {
  return String(text ?? "")
    .replace(/\r/g, "")
    .replace(/[\x00-\x08\x0b\x0c\x0e-\x1f]/g, "");
}

function compressHomePrefix(text) {
  const s = String(text ?? "");
  if (!s.includes(HOME)) return s;
  return s.split(HOME_PREFIX).join("~/");
}

function redactSecrets(text) {
  if (typeof text !== "string" || !text) return "";
  return text
    .replace(/\bgithub_pat_[A-Za-z0-9_]{16,}\b/g, "[REDACTED_GH_TOKEN]")
    .replace(/\bgh[pousr]_[A-Za-z0-9_]{16,}\b/g, "[REDACTED_GH_TOKEN]")
    .replace(/\bAIza[0-9A-Za-z_-]{20,}\b/g, "[REDACTED_GOOGLE_KEY]")
    .replace(/\bsk-[A-Za-z0-9_-]{20,}\b/g, "[REDACTED_API_KEY]")
    .replace(/\bya29\.[0-9A-Za-z_-]{15,}\b/g, "[REDACTED_OAUTH_TOKEN]")
    .replace(/\b(?:xox[baprs]-[A-Za-z0-9-]{10,}|hf_[A-Za-z0-9]{20,}|npm_[A-Za-z0-9]{20,})\b/g, "[REDACTED_TOKEN]")
    .replace(/(Authorization:\s*(?:Bearer|token)\s+)[A-Za-z0-9._-]{12,}/gi, "$1[REDACTED_GH_TOKEN]")
    .replace(/(Cookie:\s*)[^\r\n]+/gi, "$1[REDACTED_COOKIE]")
    .replace(/\b((?:__Secure-)?(?:1PSID|3PSID|SAPISID|SID|HSID|SSID)=)[^;\s"']+/g, "$1[REDACTED_COOKIE]")
    .replace(/-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----/g, "[REDACTED_PRIVATE_KEY]");
}

function expandUserPath(rawPath) {
  const p = String(rawPath ?? "").trim();
  if (p === "~") return HOME;
  if (p.startsWith("~/")) return `${HOME}/${p.slice(2)}`;
  if (!p.startsWith("/")) return `${HOME}/${p}`;
  return p;
}

function checkSensitiveNorm(p) {
  let norm = String(p ?? "").replace(/\\/g, "/").replace(/\/+/g, "/").toLowerCase();
  if (norm === "~") norm = HOME.toLowerCase();
  else if (norm.startsWith("~/")) norm = `${HOME.toLowerCase()}/${norm.slice(2)}`;
  if (!norm.startsWith("/")) norm = "/" + norm;

  if (/\/(\.git|\.config|\.gemini|\.ssh|\.gnupg|\.termux|\.claude|\.codespeak)(\/|$)/.test(norm)) {
    return true;
  }
  const base = norm.replace(/\/+$/, "").split("/").pop() || "";
  return (
    base === ".env" ||
    base.startsWith(".env.") ||
    base === "mcp_config.json" ||
    base === "auth.json" ||
    base === "nlm_auth.json" ||
    base === "rclone.conf" ||
    base === "settings.json" ||
    base === ".netrc" ||
    base === ".git-credentials" ||
    base === ".bashrc" ||
    base === ".profile" ||
    base === ".bash_profile" ||
    base === ".bash_history" ||
    base.includes("token") ||
    base.includes("secret") ||
    base.includes("api_key") ||
    base.startsWith("id_rsa") ||
    base.startsWith("id_ed25519") ||
    base.endsWith(".key") ||
    base.endsWith(".pem") ||
    base === "history.jsonl" ||
    base.startsWith("transcript") ||
    base.endsWith(".db") ||
    /\.db-(wal|shm|journal)$/.test(base) ||
    /\.sqlite3?$/.test(base)
  );
}

const sensitiveCache = new Map();

function isSensitivePath(rawPath) {
  const raw = String(rawPath ?? "").trim();
  if (!raw || raw.includes("..") || /[\x00-\x1f]/.test(raw)) return true;
  if (sensitiveCache.has(raw)) return sensitiveCache.get(raw);

  if (checkSensitiveNorm(raw)) {
    sensitiveCache.set(raw, true);
    return true;
  }
  const expanded = expandUserPath(raw);
  if (checkSensitiveNorm(expanded)) {
    sensitiveCache.set(raw, true);
    return true;
  }
  const [real, err] = os.realpath(expanded);
  const blocked = err === 0 && Boolean(real) ? checkSensitiveNorm(real) : false;
  sensitiveCache.set(raw, blocked);
  return blocked;
}

function formatObservation(rawText, opts = {}) {
  const maxLines = opts.maxLines > 0 ? opts.maxLines : 50;
  const maxChars = opts.maxChars > 0 ? opts.maxChars : 2000;
  const maxLineLen = opts.maxLineLen > 0 ? opts.maxLineLen : 240;

  const cleaned = compressHomePrefix(redactSecrets(sanitizeControlChars(rawText)));
  if (!cleaned) return "";

  const allLines = cleaned.split("\n");
  if (allLines.length > 1 && allLines[allLines.length - 1] === "") {
    allLines.pop();
  }

  const kept = [];
  let charBudget = 0;

  for (let i = 0; i < allLines.length; i++) {
    if (kept.length >= maxLines) break;
    let line = allLines[i];
    if (line.length > maxLineLen) {
      line = safeSlice(line, maxLineLen) + " ... [строка сокращена]";
    }
    const addedLen = (kept.length > 0 ? 1 : 0) + line.length;
    if (kept.length > 0 && charBudget + addedLen > maxChars) {
      break;
    }
    if (kept.length === 0 && line.length > maxChars) {
      line = safeSlice(line, maxChars) + " ... [вывод сокращён]";
    }
    kept.push(line);
    charBudget += addedLen;
  }

  const hiddenLines = allLines.length - kept.length;
  if (hiddenLines > 0) {
    kept.push(`... и ещё ${hiddenLines} строк скрыто, уточни запрос или путь`);
  }
  return kept.join("\n");
}

function cmdListDir(rawDir) {
  const raw = String(rawDir ?? "").trim();
  if (!raw || isSensitivePath(raw)) {
    std.err.puts(`ERROR: 🚨 ДОСТУП ЗАБЛОКИРОВАН: чтение защищённого пути запрещено: ${compressHomePrefix(raw)}\n`);
    std.exit(1);
  }
  const expanded = expandUserPath(raw);
  const [real, rpErr] = os.realpath(expanded);
  if (rpErr !== 0 || !real || isSensitivePath(real)) {
    std.err.puts(`ERROR: 🚨 ДОСТУП ЗАБЛОКИРОВАН или путь не найден: ${compressHomePrefix(raw)}\n`);
    std.exit(1);
  }
  const [entries, rdErr] = os.readdir(real);
  if (rdErr !== 0 || !Array.isArray(entries)) {
    std.out.puts(`Ошибка: не удалось прочитать директорию: ${compressHomePrefix(real)}\n`);
    std.exit(1);
  }

  const visible = [];
  const sorted = entries.filter((e) => e !== "." && e !== "..").sort();
  for (const name of sorted) {
    const child = `${real}/${name}`;
    if (isSensitivePath(child)) continue;
    const [st, stErr] = os.stat(child);
    if (stErr !== 0 || !st) continue;
    const isDir = (st.mode & os.S_IFMT) === os.S_IFDIR;
    visible.push(isDir ? `${name}/` : name);
  }

  const shortDir = compressHomePrefix(real) === HOME ? "~" : compressHomePrefix(real);
  const maxItems = 50;
  const shown = visible.slice(0, maxItems);
  const tail = visible.length > maxItems ? `, ... и ещё ${visible.length - maxItems}` : "";
  const listText = shown.length > 0 ? shown.join(", ") + tail : "(пусто)";
  std.out.puts(
    `Путь ${shortDir} — это директория (не файл). Доступные элементы (${visible.length}): ${listText} — укажи точный путь к файлу для READ.\n`
  );
}

function cmdGrep(opts) {
  const pattern = sanitizeControlChars(opts.pattern || "").trim();
  const rawPath = sanitizeControlChars(opts.path || HOME).trim() || HOME;
  const maxLines = opts.maxLines > 0 ? Math.min(opts.maxLines, 120) : 40;
  const context = opts.context >= 0 ? Math.min(opts.context, 5) : 0;

  if (!pattern) {
    std.out.puts("Ошибка: не указан поисковый pattern\n");
    std.exit(1);
  }
  if (rawPath.includes("..") || /[\x00-\x1f]/.test(rawPath)) {
    std.out.puts(`Ошибка: недопустимый путь '${compressHomePrefix(rawPath)}' (заблокирован)\n`);
    std.exit(1);
  }

  const expanded = expandUserPath(rawPath);
  if (expanded !== HOME && !expanded.startsWith(HOME_PREFIX)) {
    std.out.puts(`Ошибка: путь '${rawPath}' вне домашней директории $HOME (запрещён)\n`);
    std.exit(1);
  }
  if (isSensitivePath(rawPath) || isSensitivePath(expanded)) {
    std.out.puts(`Ошибка: доступ к защищённому пути запрещён: ${compressHomePrefix(expanded)}\n`);
    std.exit(1);
  }

  const [real, rpErr] = os.realpath(expanded);
  if (rpErr !== 0 || !real) {
    std.out.puts(`Ошибка: путь '${compressHomePrefix(expanded)}' не найден\n`);
    std.exit(1);
  }
  if (real !== HOME && !real.startsWith(HOME_PREFIX)) {
    std.out.puts(`Ошибка: путь '${compressHomePrefix(rawPath)}' указывает вне $HOME (запрещён)\n`);
    std.exit(1);
  }
  if (isSensitivePath(real)) {
    std.out.puts(`Ошибка: доступ к защищённому пути запрещён: ${compressHomePrefix(real)}\n`);
    std.exit(1);
  }

  const flags = ["-rnHIE"];
  if (context > 0) flags.push(`-C`, String(context));
  for (const d of EXCLUDE_DIRS) flags.push(`--exclude-dir=${d}`);
  for (const f of EXCLUDE_FILES) flags.push(`--exclude=${f}`);

  const grepArgs = flags.map(shellEscape).join(" ");
  const shCmd = `timeout 8 grep ${grepArgs} -- ${shellEscape(pattern)} ${shellEscape(real)} </dev/null 2>&1; printf '\\n__GREP_RC__:%d' $?`;
  const pipe = std.popen(`sh -c ${shellEscape(shCmd)} </dev/null`, "r");
  if (!pipe) {
    std.out.puts("Ошибка: не удалось запустить grep\n");
    std.exit(1);
  }
  const rawOut = pipe.readAsString() || "";
  pipe.close();

  let rc = 0;
  let body = rawOut;
  const rcMatch = rawOut.match(/\n__GREP_RC__:(\d+)\s*$/);
  if (rcMatch) {
    rc = parseInt(rcMatch[1], 10);
    body = rawOut.slice(0, rcMatch.index);
  }

  if (rc === 124) {
    std.out.puts("Ошибка: поиск занял слишком много времени, уточни pattern или path\n");
    std.exit(1);
  }
  if (rc === 1 || (!body.trim() && rc === 0)) {
    std.out.puts(`Ничего не найдено по '${redactSecrets(pattern)}'\n`);
    std.exit(0);
  }
  if (rc > 1) {
    std.out.puts(`Ошибка grep: ${safeSlice(redactSecrets(sanitizeControlChars(body.trim())), 200)}\n`);
    std.exit(1);
  }

  const safeLines = [];
  for (const rawLine of sanitizeControlChars(body).split("\n")) {
    if (!rawLine) continue;
    if (rawLine === "--") {
      if (safeLines.length > 0 && safeLines[safeLines.length - 1] !== "--") {
        safeLines.push("--");
      }
      continue;
    }
    const m = rawLine.match(/^(\/[^\n]+?)([:-]\d+[:-])(.*)$/);
    if (m) {
      const filePart = m[1];
      if (isSensitivePath(filePart)) continue;
      let formatted = `${compressHomePrefix(filePart)}${m[2]}${redactSecrets(m[3])}`;
      if (formatted.length > 240) {
        formatted = safeSlice(formatted, 240) + " ... [строка сокращена]";
      }
      safeLines.push(formatted);
    } else {
      let fallback = compressHomePrefix(redactSecrets(rawLine));
      if (fallback.length > 240) fallback = safeSlice(fallback, 240) + " ... [строка сокращена]";
      safeLines.push(fallback);
    }
  }

  while (safeLines.length > 0 && safeLines[safeLines.length - 1] === "--") {
    safeLines.pop();
  }

  if (safeLines.length === 0) {
    std.out.puts(`Ничего не найдено по '${redactSecrets(pattern)}'\n`);
    std.exit(0);
  }

  if (safeLines.length > maxLines) {
    const shown = safeLines.slice(0, maxLines);
    const extra = safeLines.length - maxLines;
    std.out.puts(`${shown.join("\n")}\n... и ещё ${extra} совпадений скрыто, уточни pattern или path\n`);
    std.exit(0);
  }

  std.out.puts(`${safeLines.join("\n")}\n`);
}

function main() {
  const args = scriptArgs.slice(1);
  const sub = args[0] || "";

  if (sub === "format") {
    let maxLines = 50;
    let maxChars = 2000;
    let maxLineLen = 240;
    let filePath = "";
    for (let i = 1; i < args.length; i++) {
      const a = args[i];
      if (a.startsWith("--max-lines=")) maxLines = parseInt(a.slice(12), 10) || 50;
      else if (a.startsWith("--max-chars=")) maxChars = parseInt(a.slice(12), 10) || 2000;
      else if (a.startsWith("--max-line-len=")) maxLineLen = parseInt(a.slice(15), 10) || 240;
      else if (a.startsWith("--file=")) filePath = a.slice(7);
    }
    const raw = filePath ? std.loadFile(filePath) ?? "" : std.in.readAsString() ?? "";
    const out = formatObservation(raw, { maxLines, maxChars, maxLineLen });
    if (out) std.out.puts(out + "\n");
    return;
  }

  if (sub === "listdir") {
    let dirArg = "";
    for (let i = 1; i < args.length; i++) {
      if (args[i] === "--") {
        dirArg = args[i + 1] || "";
        break;
      }
      if (!args[i].startsWith("-")) {
        dirArg = args[i];
        break;
      }
    }
    cmdListDir(dirArg);
    return;
  }

  if (sub === "grep") {
    let pattern = "";
    let pathArg = HOME;
    let maxLines = 40;
    let context = 0;
    for (let i = 1; i < args.length; i++) {
      const a = args[i];
      if (a.startsWith("--pattern=")) pattern = a.slice(10);
      else if (a.startsWith("--path=")) pathArg = a.slice(7);
      else if (a.startsWith("--max-lines=")) maxLines = parseInt(a.slice(12), 10) || 40;
      else if (a.startsWith("--context=")) context = parseInt(a.slice(10), 10) || 0;
    }
    cmdGrep({ pattern, path: pathArg, maxLines, context });
    return;
  }

  std.err.puts("Usage: qjs -m agent_obs.js <format|listdir|grep> [options]\n");
  std.exit(2);
}

main();
