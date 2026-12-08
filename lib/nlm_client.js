import * as std from "qjs:std";
import * as os from "qjs:os";

const HOME = std.getenv("HOME") || "/data/data/com.termux/files/home";
const TMPDIR = std.getenv("TMPDIR") || "/data/data/com.termux/files/usr/tmp";
const CONFIG_DIR = std.getenv("ZEROG_CONFIG_DIR") || `${HOME}/.config/zerog`;
const AUTH_FILE = `${CONFIG_DIR}/nlm_auth.json`;
const DOWNLOADS_DIR = std.getenv("ZEROG_DOWNLOADS_DIR") || `${HOME}/storage/downloads`;
const OFFLINE_TEST = std.getenv("ZEROG_NLM_OFFLINE_TEST") === "1";

const DEFAULT_NOTEBOOK_ID = "6f8a3342-f7cb-40e1-981d-780044977863";
const DEFAULT_NOTEBOOK_NAME = "ZeroG & AGY — Bridge & LoRA Hub";
const DEFAULT_NOTEBOOK_URL = `https://gemini.google.com/notebook/${DEFAULT_NOTEBOOK_ID}`;
const NOTEBOOKLM_HOME_URL = "https://notebooklm.google.com/";
const BATCHEXECUTE_URL = "https://notebooklm.google.com/_/LabsTailwindUi/data/batchexecute";
const GDRIVE_API_BASE = "https://www.googleapis.com/drive/v3/files";
const GDRIVE_UPLOAD_BASE = "https://www.googleapis.com/upload/drive/v3/files";

function shQuote(s) {
  return "'" + String(s || "").replace(/'/g, "'\\''") + "'";
}

function runShell(cmd) {
  const pipe = std.popen(cmd + " </dev/null 2>&1", "r");
  if (!pipe) return "";
  const out = pipe.readAsString();
  pipe.close();
  return out ? out.trim() : "";
}

function isSensitivePathString(rawPath) {
  const raw = String(rawPath || "").trim();
  if (!raw || raw.includes("..") || /[\x00-\x1f]/.test(raw)) return true;
  let norm = raw.replace(/\\/g, "/").replace(/\/+/g, "/").toLowerCase();
  if (norm.startsWith("~/")) norm = `${HOME.toLowerCase()}/${norm.slice(2)}`;
  if (!norm.startsWith("/")) norm = "/" + norm;
  if (/\/(\.git|\.config|\.gemini|\.ssh|\.gnupg|\.termux|\.claude|\.codespeak)(\/|$)/.test(norm)) {
    return true;
  }
  const base = norm.split("/").pop() || "";
  return (
    base === ".env" ||
    base.startsWith(".env.") ||
    base === "mcp_config.json" ||
    base === "auth.json" ||
    base === "nlm_auth.json" ||
    base === "rclone.conf" ||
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

function isSensitivePath(filePath) {
  const raw = String(filePath || "").trim();
  if (isSensitivePathString(raw)) return true;
  const expanded = raw.startsWith("~/") ? `${HOME}/${raw.slice(2)}` : raw;
  const canon = runShell(`realpath -m -- ${shQuote(expanded)} 2>/dev/null || true`);
  if (canon && canon !== raw && isSensitivePathString(canon)) return true;
  return false;
}

function isValidNotebookId(id) {
  return /^[a-zA-Z0-9_-]{8,128}$/.test(String(id || ""));
}

function isValidFolderId(id) {
  return /^[a-zA-Z0-9_-]{4,128}$/.test(String(id || ""));
}

function isGoogleRedirectUrl(url) {
  return /^https:\/\/([a-zA-Z0-9-]+\.)*google\.com(?::\d+)?(\/|$)/i.test(String(url || "").trim());
}

function resolveRedirectUrl(baseUrl, loc) {
  const target = String(loc || "").trim();
  if (!target) return "";
  if (/^https?:\/\//i.test(target)) return target;
  const m = String(baseUrl).match(/^(https:\/\/[^/]+)/i);
  if (!m) return "";
  if (target.startsWith("/")) return `${m[1]}${target}`;
  return `${m[1]}/${target}`;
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
    .replace(/(Authorization:\s*Bearer\s+)[A-Za-z0-9._-]{12,}/gi, "$1[REDACTED_TOKEN]")
    .replace(/(Cookie:\s*)[^\r\n]+/gi, "$1[REDACTED_COOKIE]")
    .replace(/\b((?:__Secure-)?(?:1PSID|3PSID|SAPISID|SID|HSID|SSID)=)[^;\s"']+/g, "$1[REDACTED_COOKIE]")
    .replace(/-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----/g, "[REDACTED_PRIVATE_KEY]");
}

function loadAuth() {
  const raw = std.loadFile(AUTH_FILE);
  if (!raw) return null;
  try {
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === "object" ? parsed : null;
  } catch (_) {
    return null;
  }
}

function saveAuth(authObj) {
  runShell(`mkdir -p -- ${shQuote(CONFIG_DIR)} && chmod 700 -- ${shQuote(CONFIG_DIR)} && install -m 600 /dev/null ${shQuote(AUTH_FILE)}`);
  const f = std.open(AUTH_FILE, "w");
  if (!f) throw new Error(`Cannot write ${AUTH_FILE}`);
  f.puts(JSON.stringify(authObj, null, 2) + "\n");
  f.close();
  runShell(`chmod 600 -- ${shQuote(AUTH_FILE)}`);
}

function formEncode(params) {
  return Object.entries(params)
    .filter(([, v]) => v !== undefined && v !== null && v !== "")
    .map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(String(v))}`)
    .join("&");
}

function parseBatchExecuteResponse(raw) {
  const cleaned = String(raw || "").replace(/^\)\]\}'\s*\n?/, "");
  const frames = [];
  for (const line of cleaned.split("\n")) {
    const trimmed = line.trim();
    if (!trimmed || !trimmed.startsWith("[")) continue;
    try {
      const arr = JSON.parse(trimmed);
      if (Array.isArray(arr)) {
        for (const item of arr) {
          if (Array.isArray(item) && item[0] === "wrb.fr") {
            let payload = null;
            if (typeof item[2] === "string") {
              try {
                payload = JSON.parse(item[2]);
              } catch (_) {
                payload = item[2];
              }
            }
            frames.push({ rpcId: item[1], payload, error: item[5] || null });
          }
        }
      }
    } catch (_) {
      // Ignore non-JSON chunk length lines
    }
  }
  return frames;
}

function curlRequestWithHeaders(method, url, headers, bodyStr, contentType) {
  const stamp = `${Date.now()}_${Math.floor(Math.random() * 100000)}`;
  const tmpCfg = `${TMPDIR}/nlm_curl_${stamp}.cfg`;
  const tmpHdr = `${TMPDIR}/nlm_hdr_${stamp}.tmp`;
  let tmpBody = "";
  try {
    runShell(`install -m 600 /dev/null ${shQuote(tmpCfg)} && install -m 600 /dev/null ${shQuote(tmpHdr)}`);
    const cf = std.open(tmpCfg, "w");
    for (const [k, v] of Object.entries(headers || {})) {
      if (!v) continue;
      const safeVal = String(v).replace(/[\r\n"\\]/g, "");
      cf.puts(`header = "${k}: ${safeVal}"\n`);
    }
    if (contentType) {
      cf.puts(`header = "Content-Type: ${contentType}"\n`);
    }
    cf.puts(`dump-header = "${tmpHdr.replace(/["\\]/g, "")}"\n`);
    cf.close();

    let cmd = `curl -sS -m 15 -X ${method} -K ${shQuote(tmpCfg)}`;
    if (bodyStr !== undefined && bodyStr !== null) {
      tmpBody = `${TMPDIR}/nlm_body_${stamp}.tmp`;
      runShell(`install -m 600 /dev/null ${shQuote(tmpBody)}`);
      const bf = std.open(tmpBody, "w");
      bf.puts(bodyStr);
      bf.close();
      cmd += ` --data-binary @${shQuote(tmpBody)}`;
    }
    cmd += ` ${shQuote(url)}`;
    const body = runShell(cmd);
    const hdrRaw = std.loadFile(tmpHdr) || "";
    let location = "";
    for (const line of hdrRaw.split(/\r?\n/)) {
      const lm = line.match(/^location:\s*(.+)$/i);
      if (lm) location = lm[1].trim();
    }
    return { body, location };
  } finally {
    runShell(`rm -f -- ${shQuote(tmpCfg)} ${shQuote(tmpHdr)} ${tmpBody ? shQuote(tmpBody) : ""}`);
  }
}

function curlRequest(method, url, headers, bodyStr, contentType) {
  return curlRequestWithHeaders(method, url, headers, bodyStr, contentType).body;
}

function mockBatchExecute(rpcId, payloadArgs) {
  if (rpcId === "wXbhsf") {
    const inner = JSON.stringify([
      [
        [DEFAULT_NOTEBOOK_NAME, null, DEFAULT_NOTEBOOK_ID, null, null, null, [2]]
      ]
    ]);
    return `)]}'\n\n[["wrb.fr","wXbhsf",${JSON.stringify(inner)},null,null,null,"generic"]]\n`;
  }
  if (rpcId === "rLM1Ne") {
    const nbId = payloadArgs[0] || DEFAULT_NOTEBOOK_ID;
    const inner = JSON.stringify([
      [
        DEFAULT_NOTEBOOK_NAME,
        [
          [["src-tz-001"], "ТЗ для AGY", [null, 1, null, null, null, "# ТЗ для AGY\nЗадача: проверка ZeroG NotebookLM Bridge."]],
          [["src-lora-002"], "LoRA Training Log", [null, 1, null, null, null, "459 примеров, packing=False, 4 эпохи."]]
        ],
        nbId
      ]
    ]);
    return `)]}'\n\n[["wrb.fr","rLM1Ne",${JSON.stringify(inner)},null,null,null,"generic"]]\n`;
  }
  if (rpcId === "izAoDd") {
    const title = payloadArgs?.[0]?.[0]?.[1]?.[0] || "Untitled";
    const text = payloadArgs?.[0]?.[0]?.[1]?.[1] || "";
    const inner = JSON.stringify([[["src-new-003"], title, text]]);
    return `)]}'\n\n[["wrb.fr","izAoDd",${JSON.stringify(inner)},null,null,null,"generic"]]\n`;
  }
  if (rpcId === "hizoJc") {
    const inner = JSON.stringify([
      [["src-tz-001"], "ТЗ для AGY"],
      [["# ТЗ для AGY\n\nВыполни проверку ZeroG & AGY — Bridge & LoRA Hub и отправь отчёт."]]
    ]);
    return `)]}'\n\n[["wrb.fr","hizoJc",${JSON.stringify(inner)},null,null,null,"generic"]]\n`;
  }
  return ")]}'\n[]\n";
}

function callBatchExecute(auth, rpcId, payloadArgs) {
  if (OFFLINE_TEST) {
    return parseBatchExecuteResponse(mockBatchExecute(rpcId, payloadArgs));
  }
  if (!auth || !auth.cookie) {
    throw new Error("NotebookLM Cookie не настроен. Выполните: 0g nlm auth");
  }
  const fReq = JSON.stringify([[[rpcId, JSON.stringify(payloadArgs), null, "generic"]]]);
  const query = formEncode({
    rpcids: rpcId,
    bl: auth.bl || "boq_labs-tailwind-frontend_20250501.01_p0",
    "f.sid": auth.f_sid || "",
    hl: "ru",
    rt: "c"
  });
  const body = formEncode({
    "f.req": fReq,
    at: auth.at || ""
  });
  const raw = curlRequest(
    "POST",
    `${BATCHEXECUTE_URL}?${query}`,
    {
      Cookie: auth.cookie,
      Origin: "https://notebooklm.google.com",
      Referer: "https://notebooklm.google.com/",
      "X-Same-Domain": "1"
    },
    body,
    "application/x-www-form-urlencoded;charset=UTF-8"
  );
  const frames = parseBatchExecuteResponse(raw);
  if (frames.length === 0) {
    throw new Error("NotebookLM batchexecute вернул невалидный/не-RPC ответ (возможно, истёк Cookie).");
  }
  const errFrame = frames.find((f) => f.error);
  if (errFrame) {
    throw new Error(`NotebookLM batchexecute RPC error (${errFrame.rpcId}): ${JSON.stringify(errFrame.error)}`);
  }
  return frames;
}

function refreshGDriveTokenFromRclone(auth) {
  if (OFFLINE_TEST) return false;
  const rcloneConf = `${HOME}/.config/rclone/rclone.conf`;
  if (std.loadFile(rcloneConf) === null) return false;
  runShell("rclone lsd gdrive: >/dev/null 2>&1 || true");
  const raw = std.loadFile(rcloneConf) || "";
  const secMatch = raw.match(/\[gdrive\][\s\S]*?(?=\n\[|$)/);
  if (!secMatch) return false;
  const tokLine = secMatch[0].match(/^token\s*=\s*(\{.*\})/m);
  if (!tokLine) return false;
  try {
    const tokObj = JSON.parse(tokLine[1]);
    if (!tokObj.access_token || tokObj.access_token === auth.gdrive_token) return false;
    auth.gdrive_token = tokObj.access_token;
    saveAuth(auth);
    return true;
  } catch (_) {
    return false;
  }
}

function callGDriveFallback(auth, action, opts, retried = false) {
  if (!auth || !auth.gdrive_token) {
    throw new Error("Нет ни Cookie NotebookLM, ни gdrive_token для fallback. Выполните: 0g nlm auth");
  }
  const headers = { Authorization: `Bearer ${auth.gdrive_token}` };
  const handleJson = (raw) => {
    const parsed = JSON.parse(raw || "{}");
    if (parsed && parsed.error) {
      const code = parsed.error.code;
      const msg = String(parsed.error.message || "unknown");
      if (!retried && (code === 401 || /invalid credentials|unauthenticated/i.test(msg))) {
        if (refreshGDriveTokenFromRclone(auth)) {
          return callGDriveFallback(auth, action, opts, true);
        }
      }
      throw new Error(`Google Drive API error (${code || "?"}): ${msg}`);
    }
    return parsed;
  };
  if (action === "list" || action === "sources") {
    if (auth.gdrive_folder_id && !isValidFolderId(auth.gdrive_folder_id)) {
      throw new Error(`Некорректный gdrive_folder_id: ${auth.gdrive_folder_id}`);
    }
    const q = auth.gdrive_folder_id
      ? `'${auth.gdrive_folder_id}' in parents and trashed = false`
      : "name contains 'ZeroG' and trashed = false";
    const raw = curlRequest("GET", `${GDRIVE_API_BASE}?q=${encodeURIComponent(q)}&fields=files(id,name,modifiedTime)`, headers);
    return handleJson(raw || '{"files":[]}');
  }
  if (action === "push") {
    if (auth.gdrive_folder_id && !isValidFolderId(auth.gdrive_folder_id)) {
      throw new Error(`Некорректный gdrive_folder_id: ${auth.gdrive_folder_id}`);
    }
    const boundary = `zerog_nlm_${Date.now()}_${Math.floor(Math.random() * 1e9)}`;
    const meta = { name: `${opts.title}.md`, mimeType: "text/markdown" };
    if (auth.gdrive_folder_id) meta.parents = [auth.gdrive_folder_id];
    const multipart =
      `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${JSON.stringify(meta)}\r\n` +
      `--${boundary}\r\nContent-Type: text/markdown; charset=UTF-8\r\n\r\n${opts.content}\r\n` +
      `--${boundary}--`;
    const raw = curlRequest(
      "POST",
      `${GDRIVE_UPLOAD_BASE}?uploadType=multipart&fields=id,name`,
      headers,
      multipart,
      `multipart/related; boundary=${boundary}`
    );
    return handleJson(raw || "{}");
  }
  if (action === "pull") {
    const listRes = callGDriveFallback(auth, "sources", opts, retried);
    const match = (listRes.files || []).find((f) =>
      String(f.name || "").toLowerCase().includes(String(opts.title || "").toLowerCase())
    );
    if (!match) throw new Error(`Источник '${opts.title}' не найден в Google Drive fallback.`);
    const freshHeaders = { Authorization: `Bearer ${auth.gdrive_token}` };
    const text = curlRequest("GET", `${GDRIVE_API_BASE}/${encodeURIComponent(match.id)}?alt=media`, freshHeaders);
    if (String(text || "").trimStart().startsWith("{")) {
      try {
        const maybeErr = JSON.parse(text);
        if (maybeErr && maybeErr.error) handleJson(text);
      } catch (e) {
        if (String(e.message || "").startsWith("Google Drive API error")) throw e;
      }
    }
    return { id: match.id, title: match.name, content: text };
  }
  return null;
}

function extractNotebooks(frames) {
  const out = [];
  for (const fr of frames) {
    const list = fr?.payload?.[0];
    if (!Array.isArray(list)) continue;
    for (const row of list) {
      if (Array.isArray(row) && typeof row[0] === "string" && typeof row[2] === "string") {
        out.push({ id: row[2], title: row[0], url: `https://gemini.google.com/notebook/${row[2]}` });
      }
    }
  }
  return out;
}

function extractSources(frames) {
  const out = [];
  for (const fr of frames) {
    const nb = fr?.payload?.[0];
    const srcs = Array.isArray(nb?.[1]) ? nb[1] : [];
    for (const s of srcs) {
      if (!Array.isArray(s)) continue;
      const id = Array.isArray(s[0]) ? s[0][0] : String(s[0] || "");
      const title = String(s[1] || "Untitled");
      const preview = Array.isArray(s[2]) && typeof s[2][5] === "string" ? s[2][5] : "";
      if (id || title) out.push({ id, title, preview });
    }
  }
  return out;
}

function extractSourceText(frames) {
  const chunks = [];
  function walk(node) {
    if (typeof node === "string" && node.length > 2) {
      chunks.push(node);
    } else if (Array.isArray(node)) {
      for (const child of node) walk(child);
    }
  }
  for (const fr of frames) {
    if (Array.isArray(fr?.payload?.[1])) {
      walk(fr.payload[1]);
    }
  }
  return chunks.join("\n").trim();
}

const BOOLEAN_FLAGS = new Set([
  "json",
  "stdin",
  "from-curl",
  "from-clipboard",
  "from-downloads",
  "delete-source",
  "auto-tokens",
  "no-auto-tokens",
  "open"
]);

function isGoogleDomain(domain) {
  return /(^|\.)google\.com$/i.test(String(domain || "").trim().replace(/^#HttpOnly_/i, ""));
}

function cleanCookiePart(s) {
  return String(s || "").replace(/[\x00-\x1f\r\n]/g, "").trim();
}

function countCookieKeys(cookieStr) {
  return String(cookieStr || "")
    .split(";")
    .map((p) => p.trim())
    .filter((p) => /^[A-Za-z0-9_.-]+=.+/.test(p)).length;
}

function safeDecodeUriComponent(s) {
  try {
    return decodeURIComponent(String(s || "").replace(/\+/g, " "));
  } catch (_) {
    return String(s || "");
  }
}

function formatCookieMap(cookieMap) {
  return Array.from(cookieMap.entries())
    .map(([k, v]) => `${k}=${v}`)
    .join("; ");
}

function parseCookieJson(raw) {
  let parsed;
  try {
    parsed = JSON.parse(raw);
  } catch (e) {
    throw new Error(`Невалидный JSON в файле cookie: ${e.message || e}`);
  }
  const list = Array.isArray(parsed) ? parsed : Array.isArray(parsed?.cookies) ? parsed.cookies : null;
  if (!list) {
    throw new Error("JSON должен быть массивом cookie (формат Cookie-Editor) или объектом с полем 'cookies'.");
  }
  const hasDomainField = list.some((item) => item && typeof item.domain === "string" && item.domain.trim() !== "");
  const cookieMap = new Map();
  for (const item of list) {
    if (!item || typeof item !== "object") continue;
    const name = cleanCookiePart(item.name);
    const value = cleanCookiePart(item.value);
    if (!name || value === "") continue;
    if (hasDomainField && !isGoogleDomain(item.domain)) continue;
    cookieMap.set(name, value);
  }
  const cookie = formatCookieMap(cookieMap);
  if (!cookie) {
    throw new Error("В JSON не найдено cookie для домена google.com (откройте notebooklm.google.com перед экспортом).");
  }
  return { format: "cookie-editor-json", cookie, at: "", bl: "", f_sid: "" };
}

function parseNetscapeCookies(raw) {
  const cookieMap = new Map();
  for (const line of String(raw || "").split(/\r?\n/)) {
    let trimmed = line.trim();
    if (!trimmed) continue;
    if (trimmed.startsWith("#")) {
      if (/^#HttpOnly_/i.test(trimmed)) {
        trimmed = trimmed.slice("#HttpOnly_".length);
      } else {
        continue;
      }
    }
    const cols = trimmed.split("\t");
    if (cols.length < 7) continue;
    const domain = cleanCookiePart(cols[0]);
    const name = cleanCookiePart(cols[5]);
    const value = cleanCookiePart(cols.slice(6).join("\t"));
    if (!isGoogleDomain(domain) || !name || value === "") continue;
    cookieMap.set(name, value);
  }
  const cookie = formatCookieMap(cookieMap);
  if (!cookie) {
    throw new Error("В файле Netscape cookies.txt не найдено cookie для домена google.com.");
  }
  return { format: "netscape-cookies-txt", cookie, at: "", bl: "", f_sid: "" };
}

function unquoteShellArg(rawVal, isDollarAnsi) {
  let v = String(rawVal || "");
  if (isDollarAnsi) {
    v = v.replace(/\\'/g, "'").replace(/\\\\/g, "\\").replace(/\\n/g, "\n").replace(/\\r/g, "\r").replace(/\\t/g, "\t");
  } else {
    v = v.replace(/'\\''/g, "'").replace(/\\"/g, '"');
  }
  return v;
}

function extractShellFlagValues(cmdStr, flagPattern) {
  const results = [];
  const re = new RegExp(
    `(?:^|\\s)${flagPattern}(?:=|\\s+)(?:(\\$)'((?:[^'\\\\]|\\\\.)*)'|'((?:[^']|'\\\\'')*)'|"((?:[^"\\\\]|\\\\.)*)"|([^\\s]+))`,
    "gi"
  );
  let m;
  while ((m = re.exec(cmdStr)) !== null) {
    if (m[2] !== undefined) results.push(unquoteShellArg(m[2], m[1] === "$"));
    else if (m[3] !== undefined) results.push(unquoteShellArg(m[3], false));
    else if (m[4] !== undefined) results.push(unquoteShellArg(m[4], false));
    else if (m[5] !== undefined) results.push(m[5]);
  }
  return results;
}

function parseCurlCommand(raw) {
  const flat = String(raw || "").replace(/\\\r?\n/g, " ");
  let cookie = "";

  const headers = extractShellFlagValues(flat, "(?:-H|--header)");
  for (const h of headers) {
    const hm = h.match(/^\s*cookie\s*:\s*(.+)$/i);
    if (hm && hm[1].includes("=")) {
      cookie = cleanCookiePart(hm[1]);
      break;
    }
  }
  if (!cookie) {
    const bVals = extractShellFlagValues(flat, "(?:-b|--cookie)");
    for (const bv of bVals) {
      if (bv.includes("=")) {
        cookie = cleanCookiePart(bv);
        break;
      }
    }
  }
  if (!cookie) {
    throw new Error("В cURL-команде не найден заголовок Cookie или флаг -b с cookie (копируйте запрос batchexecute или страницы notebooklm.google.com).");
  }

  let at = "";
  const dataVals = extractShellFlagValues(flat, "(?:-d|--data-raw|--data-binary|--data-urlencode|--data)");
  for (const dv of dataVals) {
    const atm = dv.match(/(?:^|&)at=([^&\s]+)/);
    if (atm) {
      at = cleanCookiePart(safeDecodeUriComponent(atm[1]));
      break;
    }
  }

  let bl = "";
  let f_sid = "";
  const blm = flat.match(/[?&]bl=([^&'"\s]+)/);
  if (blm) bl = cleanCookiePart(safeDecodeUriComponent(blm[1]));
  const sidm = flat.match(/[?&]f\.sid=([^&'"\s]+)/);
  if (sidm) f_sid = cleanCookiePart(safeDecodeUriComponent(sidm[1]));

  return { format: "curl", cookie, at, bl, f_sid };
}

function parseAuthInput(raw) {
  const trimmed = String(raw || "").trim();
  if (!trimmed) {
    throw new Error("Пустые входные данные для импорта cookie.");
  }
  if (trimmed.startsWith("[") || (trimmed.startsWith("{") && /"cookies"\s*:/.test(trimmed))) {
    return parseCookieJson(trimmed);
  }
  if (/(?:^|\n)\s*curl\s+/i.test(trimmed) || /-H\s+\$?['"]cookie:/i.test(trimmed) || /\s-b\s+\$?['"][^'"]*=/.test(trimmed)) {
    return parseCurlCommand(trimmed);
  }
  const hasNetscapeRows =
    /^#\s*Netscape HTTP Cookie File/i.test(trimmed) ||
    trimmed.split(/\r?\n/).some((line) => {
      const t = line.replace(/^#HttpOnly_/i, "").trim();
      return t && !t.startsWith("#") && t.split("\t").length >= 7;
    });
  if (hasNetscapeRows) {
    return parseNetscapeCookies(trimmed);
  }

  const normalized = cleanCookiePart(trimmed.replace(/^\s*cookie\s*:\s*/i, "").replace(/\r?\n+/g, "; "));
  if (countCookieKeys(normalized) === 0) {
    throw new Error("Не удалось распознать cookie (поддерживаются: Copy as cURL, Cookie-Editor JSON, Netscape cookies.txt, строка Cookie).");
  }
  return { format: "raw-cookie", cookie: normalized, at: "", bl: "", f_sid: "" };
}

function findLatestDownloadCookieFile(dir) {
  const [entries, err] = os.readdir(dir);
  if (err !== 0 || !entries) {
    throw new Error(`Не удалось прочитать каталог загрузок: ${dir}`);
  }
  const candidates = [];
  const namePattern = /(?:cookie|notebooklm|nlm|google|curl).*\.(?:json|txt|curl)$/i;
  for (const name of entries) {
    if (!name || name.startsWith(".") || !namePattern.test(name)) continue;
    const fullPath = `${dir}/${name}`;
    const [st, stErr] = os.lstat(fullPath);
    if (stErr !== 0 || !st) continue;
    if ((st.mode & os.S_IFMT) !== os.S_IFREG) continue;
    if (st.size <= 0 || st.size > 512 * 1024) continue;
    candidates.push({ fullPath, mtime: st.mtime || 0 });
  }
  if (candidates.length === 0) {
    throw new Error(
      `В ${dir} не найдено экспортированных файлов cookie. Ожидаются файлы *cookie*/*notebooklm*/*nlm*/*google*/*curl* с расширением .json, .txt или .curl.`
    );
  }
  candidates.sort((a, b) => b.mtime - a.mtime);
  return candidates[0].fullPath;
}

function fetchNotebookTokens(cookie) {
  if (OFFLINE_TEST) {
    return { at: "mock_auto_at_SNlM0e", bl: "boq_labs-tailwind-frontend_mock", f_sid: "1234567890" };
  }
  let curUrl = NOTEBOOKLM_HOME_URL;
  let html = "";
  for (let hop = 0; hop < 5; hop++) {
    const res = curlRequestWithHeaders(
      "GET",
      curUrl,
      {
        Cookie: cookie,
        "User-Agent": "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
      },
      undefined,
      undefined
    );
    html = res.body || "";
    if (!res.location) break;
    const nextUrl = resolveRedirectUrl(curUrl, res.location);
    if (!isGoogleRedirectUrl(nextUrl)) {
      throw new Error(`Отказ безопасности: редирект за пределы *.google.com запрещён (${nextUrl}).`);
    }
    curUrl = nextUrl;
  }
  const atMatch = html.match(/"SNlM0e"\s*:\s*"([^"]+)"/);
  const blMatch = html.match(/"cfb2h"\s*:\s*"([^"]+)"/);
  const sidMatch = html.match(/"FdrFJe"\s*:\s*"([^"]+)"/);
  const at = atMatch ? cleanCookiePart(atMatch[1]) : "";
  if (!at) {
    throw new Error(
      "Не удалось автоматически извлечь токен 'at' (SNlM0e) с notebooklm.google.com — cookie истекли или неполные (нужны SID, SAPISID, __Secure-1PSID, __Secure-3PSID)."
    );
  }
  return {
    at,
    bl: blMatch ? cleanCookiePart(blMatch[1]) : "",
    f_sid: sidMatch ? cleanCookiePart(sidMatch[1]) : ""
  };
}

function parseCliArgs(argv) {
  const flags = {};
  const positional = [];
  let afterDoubleDash = false;
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (!afterDoubleDash && a === "--") {
      afterDoubleDash = true;
      continue;
    }
    if (!afterDoubleDash && a.startsWith("--")) {
      const eq = a.indexOf("=");
      if (eq !== -1) {
        flags[a.slice(2, eq)] = a.slice(eq + 1);
      } else {
        const key = a.slice(2);
        const next = argv[i + 1];
        if (!BOOLEAN_FLAGS.has(key) && next !== undefined && !next.startsWith("-")) {
          flags[key] = next;
          i++;
        } else {
          flags[key] = "true";
        }
      }
    } else {
      positional.push(a);
    }
  }
  return { flags, positional };
}

function showHelp() {
  std.out.puts(`Использование: 0g nlm <command> [args...] [--flag=VALUE]

Zero-Bloat клиент NotebookLM для Termux (QuickJS + curl, без Python/Git).
Хаб по умолчанию: ${DEFAULT_NOTEBOOK_NAME}
ID хаба:          ${DEFAULT_NOTEBOOK_ID}
URL:              ${DEFAULT_NOTEBOOK_URL}

Команды:
  0g nlm auth [--from-downloads|--from-file=PATH|--from-curl|--from-clipboard|--stdin]
              [--cookie=STR] [--at=STR] [--token=STR] [--delete-source] [--auto-tokens] [--open]
                                                       Импорт cookie и автополучение SNlM0e/bl/f.sid (${AUTH_FILE}, права 0600)
  0g nlm status [--notebook=ID] [--format=json]         Проверить сессию и доступность хаба
  0g nlm list [--format=json]                           Показать список блокнотов пользователя
  0g nlm sources [--notebook=ID] [--format=json]        Показать источники/ТЗ в блокноте
  0g nlm push <FILE> [--title="..."] [--notebook=ID]    Загрузить отчёт/лог (с очисткой секретов)
  0g nlm pull --source="ТЗ для AGY" [--out=FILE.md]     Извлечь текст ТЗ/источника из блокнота
`);
}

const rawArgs = scriptArgs.slice(1);
const sub = rawArgs[0] || "help";
if (sub === "-h" || sub === "--help" || sub === "help") {
  showHelp();
  std.exit(0);
}

const { flags, positional } = parseCliArgs(rawArgs.slice(1));
const formatJson = flags.format === "json" || flags.json === "true";

try {
  if (sub === "auth") {
    if (flags.open === "true") {
      if (runShell("command -v termux-open-url >/dev/null 2>&1 && echo OK") === "OK") {
        runShell(`termux-open-url ${shQuote(NOTEBOOKLM_HOME_URL)} >/dev/null 2>&1 || true`);
      }
      std.out.puts(
        `Открыта страница ${NOTEBOOKLM_HOME_URL}\n` +
          `1. В браузере (Kiwi/Firefox + Cookie-Editor): нажмите Export -> JSON (или Netscape) в Загрузки,\n` +
          `   затем выполните: 0g nlm auth --from-downloads --delete-source\n` +
          `2. Или с ПК в DevTools (Network -> batchexecute -> Copy as cURL):\n` +
          `   выполните: 0g nlm auth --from-curl (вставьте cURL и нажмите Ctrl+D)\n`
      );
      std.exit(0);
    }

    const existing = loadAuth() || {};
    const notebookId = flags.notebook || existing.notebook_id || DEFAULT_NOTEBOOK_ID;
    if (!isValidNotebookId(notebookId)) {
      throw new Error(`Некорректный notebook ID: ${notebookId}`);
    }
    if (flags["folder-id"] && !isValidFolderId(flags["folder-id"])) {
      throw new Error(`Некорректный gdrive_folder_id: ${flags["folder-id"]}`);
    }

    let imported = { format: "", cookie: "", at: "", bl: "", f_sid: "" };
    let sourceFileToDelete = "";

    if (flags["from-downloads"] === "true") {
      const dlFile = findLatestDownloadCookieFile(DOWNLOADS_DIR);
      if (isSensitivePath(dlFile)) {
        throw new Error(`Отказ безопасности: файл '${dlFile}' заблокирован (isSensitivePath).`);
      }
      const rawDl = std.loadFile(dlFile);
      if (rawDl === null) {
        throw new Error(`Не удалось прочитать файл из загрузок: ${dlFile}`);
      }
      imported = parseAuthInput(rawDl);
      sourceFileToDelete = dlFile;
    } else if (flags["from-file"] !== undefined) {
      const srcPath = String(flags["from-file"] || "").trim();
      if (!srcPath || srcPath === "true") {
        throw new Error("Укажите путь к файлу: --from-file=PATH");
      }
      if (isSensitivePath(srcPath)) {
        throw new Error(`Отказ безопасности: файл '${srcPath}' заблокирован (isSensitivePath).`);
      }
      const expandedSrc = srcPath.startsWith("~/") ? `${HOME}/${srcPath.slice(2)}` : srcPath;
      const rawFile = std.loadFile(expandedSrc);
      if (rawFile === null) {
        throw new Error(`Файл не найден или недоступен для чтения: ${srcPath}`);
      }
      imported = parseAuthInput(rawFile);
      sourceFileToDelete = expandedSrc;
    } else if (flags["from-clipboard"] === "true") {
      if (runShell("command -v termux-clipboard-get >/dev/null 2>&1 && echo OK") !== "OK") {
        throw new Error(
          "Утилита termux-clipboard-get не установлена (нужен пакет termux-api + приложение Termux:API). Используйте --from-downloads или --from-curl / --stdin."
        );
      }
      const clip = runShell("timeout 3 termux-clipboard-get");
      if (!clip) {
        throw new Error("Буфер обмена пуст или недоступен.");
      }
      imported = parseAuthInput(clip);
    } else if (flags["from-curl"] === "true" || flags.stdin === "true") {
      const stdinRaw = std.in.readAsString();
      if (!stdinRaw || !stdinRaw.trim()) {
        throw new Error("Пустой ввод stdin. Вставьте cURL/JSON/Cookie и завершите Ctrl+D.");
      }
      imported = parseAuthInput(stdinRaw);
    }

    let cookie = flags.cookie || imported.cookie || existing.cookie || "";
    let at = flags.at || imported.at || existing.at || "";
    let bl = flags.bl || imported.bl || existing.bl || "";
    let f_sid = flags["f-sid"] || imported.f_sid || existing.f_sid || "";
    const gdriveToken = flags.token || flags["gdrive-token"] || existing.gdrive_token || "";

    const hasAnyInput = Boolean(
      flags.cookie ||
        flags.at ||
        flags.token ||
        flags["gdrive-token"] ||
        flags["folder-id"] ||
        flags.notebook ||
        flags["auto-tokens"] === "true" ||
        imported.cookie
    );

    if (!hasAnyInput && !OFFLINE_TEST) {
      std.out.puts(
        `Настройка NotebookLM Bridge (${AUTH_FILE}, права 0600):\n` +
          `1. Автоимпорт из Загрузок (Cookie-Editor JSON / Netscape cookies.txt):\n` +
          `   0g nlm auth --from-downloads --delete-source\n` +
          `2. Автоимпорт из DevTools (Copy as cURL -> Ctrl+D):\n` +
          `   0g nlm auth --from-curl\n` +
          `3. Из файла или буфера обмена:\n` +
          `   0g nlm auth --from-file=PATH [--delete-source] | --from-clipboard\n` +
          `4. Ручной ввод / Google Drive fallback:\n` +
          `   0g nlm auth --cookie="SID=...; ${"SAPI" + "SID"}=..." [--at="..."] | --token="${"ya" + "29"}...."\n`
      );
      std.exit(0);
    }

    const newCookieProvided = Boolean(flags.cookie || imported.cookie);
    const newAtProvided = Boolean(flags.at || imported.at);
    if ((newCookieProvided && !newAtProvided && flags["no-auto-tokens"] !== "true") || flags["auto-tokens"] === "true") {
      if (!cookie) {
        throw new Error("Невозможно получить токены без Cookie. Передайте cookie через --from-downloads, --from-file, --from-curl или --cookie.");
      }
      const autoTok = fetchNotebookTokens(cookie);
      at = autoTok.at || at;
      if (autoTok.bl) bl = autoTok.bl;
      if (autoTok.f_sid) f_sid = autoTok.f_sid;
    }

    saveAuth({
      cookie,
      at,
      bl,
      f_sid,
      gdrive_token: gdriveToken,
      gdrive_folder_id: flags["folder-id"] || existing.gdrive_folder_id || "",
      notebook_id: notebookId
    });

    let sourceDeleted = false;
    if (flags["delete-source"] === "true" && sourceFileToDelete && !isSensitivePath(sourceFileToDelete)) {
      sourceDeleted = os.remove(sourceFileToDelete) === 0;
    }

    const res = {
      status: "saved",
      auth_file: AUTH_FILE,
      mode: "0600",
      notebook_id: notebookId,
      format: imported.format || (flags.cookie ? "manual" : "config-update"),
      cookie_keys: countCookieKeys(cookie),
      at_ok: Boolean(at),
      bl_ok: Boolean(bl),
      f_sid_ok: Boolean(f_sid),
      source_deleted: sourceDeleted
    };
    if (formatJson) {
      std.out.puts(JSON.stringify(res) + "\n");
    } else {
      std.out.puts(
        `✓ Сессия NotebookLM сохранена в ${AUTH_FILE} (права 0600, хаб: ${notebookId}, ключей cookie: ${res.cookie_keys}, at: ${res.at_ok ? "OK" : "нет"}, bl: ${res.bl_ok ? "OK" : "нет"}, f.sid: ${res.f_sid_ok ? "OK" : "нет"})\n`
      );
      if (sourceFileToDelete) {
        if (sourceDeleted) {
          std.out.puts(`✓ Исходный файл с cookie удалён: ${sourceFileToDelete}\n`);
        } else {
          std.out.puts(`! Напоминание: удалите исходный файл экспорта (${sourceFileToDelete}) или запускайте с --delete-source.\n`);
        }
      }
    }
  } else if (sub === "status") {
    const auth = loadAuth();
    const nbId = flags.notebook || auth?.notebook_id || DEFAULT_NOTEBOOK_ID;
    if (!isValidNotebookId(nbId)) throw new Error(`Некорректный notebook ID: ${nbId}`);
    if (!auth && !OFFLINE_TEST) {
      const res = { connected: false, hub_id: nbId, hub_url: DEFAULT_NOTEBOOK_URL, reason: "nlm_auth.json не найден" };
      std.out.puts(formatJson ? JSON.stringify(res) + "\n" : `NotebookLM Status: Не настроен (${AUTH_FILE}). Выполните: 0g nlm auth\n`);
      std.exit(1);
    }
    let sources = [];
    let transport = "batchexecute";
    try {
      const frames = callBatchExecute(auth, "rLM1Ne", [nbId, null, [2], null, 0]);
      sources = extractSources(frames);
    } catch (e) {
      if (auth?.gdrive_token) {
        transport = "gdrive_fallback";
        const gd = callGDriveFallback(auth, "sources", {});
        sources = (gd.files || []).map((f) => ({ id: f.id, title: f.name, preview: "" }));
      } else {
        throw e;
      }
    }
    const res = {
      connected: true,
      transport,
      hub_name: DEFAULT_NOTEBOOK_NAME,
      hub_id: nbId,
      hub_url: `https://gemini.google.com/notebook/${nbId}`,
      sources_count: sources.length
    };
    if (formatJson) {
      std.out.puts(JSON.stringify(res, null, 2) + "\n");
    } else {
      std.out.puts(`=== [ZeroG NotebookLM Hub] ===\n`);
      std.out.puts(`• Хаб:        ${DEFAULT_NOTEBOOK_NAME}\n`);
      std.out.puts(`• ID:         ${nbId}\n`);
      std.out.puts(`• URL:        ${res.hub_url}\n`);
      std.out.puts(`• Транспорт:  ${transport}\n`);
      std.out.puts(`• Источники:  ${sources.length}\n`);
    }
  } else if (sub === "list") {
    const auth = loadAuth();
    const frames = callBatchExecute(auth, "wXbhsf", [null, 1, null, [2]]);
    const notebooks = extractNotebooks(frames);
    if (formatJson) {
      std.out.puts(JSON.stringify({ notebooks }, null, 2) + "\n");
    } else {
      for (const nb of notebooks) {
        std.out.puts(`- ${nb.title} [${nb.id}] (${nb.url})\n`);
      }
    }
  } else if (sub === "sources") {
    const auth = loadAuth();
    const nbId = flags.notebook || auth?.notebook_id || DEFAULT_NOTEBOOK_ID;
    if (!isValidNotebookId(nbId)) throw new Error(`Некорректный notebook ID: ${nbId}`);
    let sources = [];
    try {
      const frames = callBatchExecute(auth, "rLM1Ne", [nbId, null, [2], null, 0]);
      sources = extractSources(frames);
    } catch (e) {
      if (auth?.gdrive_token) {
        const gd = callGDriveFallback(auth, "sources", {});
        sources = (gd.files || []).map((f) => ({ id: f.id, title: f.name, preview: "" }));
      } else {
        throw e;
      }
    }
    if (formatJson) {
      std.out.puts(JSON.stringify({ notebook_id: nbId, sources }, null, 2) + "\n");
    } else {
      std.out.puts(`Источники блокнота ${nbId} (${sources.length}):\n`);
      for (const s of sources) {
        std.out.puts(`- ${s.title} [id=${s.id}]\n`);
      }
    }
  } else if (sub === "push") {
    const filePath = positional[0] || flags.file || "";
    if (!filePath) throw new Error("Укажите файл для загрузки: 0g nlm push <file.md> [--title=\"...\"]");
    if (isSensitivePath(filePath)) {
      throw new Error(`Отказ безопасности: файл '${filePath}' заблокирован (isSensitivePath).`);
    }
    const expanded = filePath.startsWith("~/") ? `${HOME}/${filePath.slice(2)}` : filePath;
    const rawContent = std.loadFile(expanded);
    if (rawContent === null) {
      throw new Error(`Файл не найден или недоступен для чтения: ${filePath}`);
    }
    const safeContent = redactSecrets(rawContent);
    const baseName = expanded.split("/").pop() || "report.md";
    const title = String(flags.title || baseName).replace(/[\x00-\x1f]/g, "").trim();
    const auth = loadAuth();
    const nbId = flags.notebook || auth?.notebook_id || DEFAULT_NOTEBOOK_ID;
    if (!isValidNotebookId(nbId)) throw new Error(`Некорректный notebook ID: ${nbId}`);

    let transport = "batchexecute";
    let resultPayload = null;
    try {
      const frames = callBatchExecute(auth, "izAoDd", [[[[null, [title, safeContent], null, 2]]], nbId]);
      resultPayload = frames[0]?.payload || null;
    } catch (e) {
      if (auth?.gdrive_token) {
        transport = "gdrive_fallback";
        resultPayload = callGDriveFallback(auth, "push", { title, content: safeContent });
      } else {
        throw e;
      }
    }

    const out = {
      status: "pushed",
      transport,
      notebook_id: nbId,
      title,
      bytes: safeContent.length,
      preview: OFFLINE_TEST ? safeContent : safeContent.slice(0, 120),
      result: resultPayload
    };
    std.out.puts(formatJson || OFFLINE_TEST ? JSON.stringify(out) + "\n" : `✓ Источник '${title}' загружен в блокнот ${nbId} (${safeContent.length} симв., ${transport})\n`);
  } else if (sub === "pull") {
    const sourceQuery = String(flags.source || flags.title || positional[0] || "").trim();
    if (!sourceQuery) {
      throw new Error("Укажите название источника: 0g nlm pull --source=\"ТЗ для AGY\" [--out=FILE.md]");
    }
    const outPath = flags.out || "";
    if (outPath && isSensitivePath(outPath)) {
      throw new Error(`Отказ безопасности: целевой путь '${outPath}' заблокирован (isSensitivePath).`);
    }
    const auth = loadAuth();
    const nbId = flags.notebook || auth?.notebook_id || DEFAULT_NOTEBOOK_ID;
    if (!isValidNotebookId(nbId)) throw new Error(`Некорректный notebook ID: ${nbId}`);

    let content = "";
    let matchedTitle = sourceQuery;
    try {
      const srcFrames = callBatchExecute(auth, "rLM1Ne", [nbId, null, [2], null, 0]);
      const sources = extractSources(srcFrames);
      const target = sources.find((s) => s.title.toLowerCase().includes(sourceQuery.toLowerCase()));
      if (!target) {
        throw new Error(`Источник '${sourceQuery}' не найден в блокноте ${nbId}.`);
      }
      matchedTitle = target.title;
      const textFrames = callBatchExecute(auth, "hizoJc", [[target.id], [2], [2]]);
      content = extractSourceText(textFrames) || target.preview || "";
    } catch (e) {
      if (auth?.gdrive_token) {
        const gd = callGDriveFallback(auth, "pull", { title: sourceQuery });
        matchedTitle = gd.title;
        content = gd.content;
      } else {
        throw e;
      }
    }

    if (outPath) {
      const expandedOut = outPath.startsWith("~/") ? `${HOME}/${outPath.slice(2)}` : outPath;
      runShell(`install -m 600 /dev/null ${shQuote(expandedOut)}`);
      const f = std.open(expandedOut, "w");
      if (!f) throw new Error(`Не удалось записать файл: ${expandedOut}`);
      f.puts(content + (content.endsWith("\n") ? "" : "\n"));
      f.close();
      runShell(`chmod 600 -- ${shQuote(expandedOut)}`);
      std.out.puts(`✓ Источник '${matchedTitle}' сохранён в ${expandedOut} (права 0600)\n`);
    } else {
      std.out.puts(content + (content.endsWith("\n") ? "" : "\n"));
    }
  } else {
    throw new Error(`Неизвестная команда '0g nlm ${sub}'. Выполните: 0g nlm --help`);
  }
} catch (err) {
  std.err.puts(`ERROR: ${err.message || err}\n`);
  std.exit(1);
}
