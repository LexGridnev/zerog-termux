import * as std from "qjs:std";

const HOME = std.getenv("HOME") || "/data/data/com.termux/files/home";
const DEFAULT_INI = `${HOME}/.config/zerog/models.ini`;
const DEFAULT_MODEL = std.getenv("LLM_DEFAULT_MODEL") || `${HOME}/.local/share/microagy/gemma-3-1b-it-zerog-Q4_0.gguf`;

function errExit(msg, code = 2) {
  std.err.puts(`ERROR: ${msg}\n`);
  std.exit(code);
}

function isSensitiveOrUnsafePath(rawPath) {
  const p = String(rawPath || "").trim();
  if (!p || /[\x00-\x1f]/.test(p)) return true;
  if (p.includes("..")) return true;
  const low = p.toLowerCase();
  if (
    /\/(\.ssh|\.gnupg|\.claude|\.codespeak|\.config\/zerog)\//.test(low) ||
    low.includes("github_token") ||
    low.includes("api_key") ||
    low.includes("secret") ||
    low.includes("auth.json") ||
    low.endsWith(".env") ||
    low.endsWith(".key") ||
    low.endsWith(".pem")
  ) {
    return true;
  }
  return !p.startsWith("/");
}

function defaultPresets() {
  return {
    "fast-1b": {
      name: "fast-1b",
      model: DEFAULT_MODEL,
      ctx_size: 6144,
      np: 2,
      kv_per_slot: 3072,
      sleep_idle: 300,
      min_mem_mb: 1350
    }
  };
}

function parseModelsIni(iniPath) {
  const presets = {};
  const raw = std.loadFile(iniPath);
  if (!raw) return defaultPresets();

  let cur = null;
  for (const rawLine of raw.split("\n")) {
    const line = rawLine.trim();
    if (!line || line.startsWith("#") || line.startsWith(";")) continue;
    const secMatch = line.match(/^\[([a-zA-Z0-9_.-]+)\]$/);
    if (secMatch) {
      cur = secMatch[1];
      presets[cur] = {
        name: cur,
        model: "",
        ctx_size: 6144,
        np: 2,
        kv_per_slot: 3072,
        sleep_idle: 300,
        min_mem_mb: 1350
      };
      continue;
    }
    if (!cur) continue;
    const eqIdx = line.indexOf("=");
    if (eqIdx === -1) continue;
    const key = line.slice(0, eqIdx).trim().toLowerCase();
    const val = line.slice(eqIdx + 1).trim();
    if (key === "model") presets[cur].model = val;
    else if (key === "ctx-size" || key === "ctx_size") presets[cur].ctx_size = parseInt(val, 10) || 6144;
    else if (key === "parallel" || key === "np") presets[cur].np = parseInt(val, 10) || 2;
    else if (key === "kv-unified-per-slot" || key === "kv_per_slot") presets[cur].kv_per_slot = parseInt(val, 10) || 3072;
    else if (key === "sleep-idle-seconds" || key === "sleep_idle") presets[cur].sleep_idle = parseInt(val, 10) || 300;
    else if (key === "min-mem-mb" || key === "min_mem_mb") presets[cur].min_mem_mb = parseInt(val, 10) || 1350;
  }
  return Object.keys(presets).length > 0 ? presets : defaultPresets();
}

function validatePreset(p) {
  if (!p || !p.name) return { valid: false, reason: "missing preset" };
  if (isSensitiveOrUnsafePath(p.model)) return { valid: false, reason: `unsafe model path: ${p.model}` };
  if (p.ctx_size < 512 || p.np < 1 || p.kv_per_slot < 256) return { valid: false, reason: "invalid context geometry" };
  return { ...p, valid: true };
}

function routeTask(query, mode = "ask") {
  const q = String(query || "").toLowerCase();
  const normMode = ["ask", "exec", "chat", "agent", "decide"].includes(mode) ? mode : "ask";
  const slot = normMode === "chat" || normMode === "agent" ? 1 : 0;
  const heavyRe = /(рефакторинг|refactor|весь проект|multi-?file|несколько файл|архитектур)/i;
  const cloudRecommended = heavyRe.test(q);
  const complexity = cloudRecommended ? "heavy" : (normMode === "agent" ? "agentic" : "simple");
  return {
    slot,
    mode: normMode,
    preset: "fast-1b",
    complexity,
    cloud_recommended: cloudRecommended
  };
}

function assessResponse(query, answer, mode = "ask") {
  const rt = routeTask(query, mode);
  const ans = String(answer || "").replace(/\r/g, "").trim();
  const refusalRe = /^(?:не\s+знаю|извините|к\s+сожалению|не\s+могу(?:\s+ответить)?|нет\s+информации|затрудняюсь|i\s+don'?t\s+know|sorry|cannot)/i;

  if (!ans) {
    return { route: "cloud", escalate: true, complexity: rt.complexity, slot: rt.slot, confidence: 0.0, reason: "local_empty" };
  }
  if (refusalRe.test(ans) || /не\s+знаю\s*[—\-]/i.test(ans) || /я\s+помогаю\s+только\s+с\s+termux/i.test(ans)) {
    return { route: "cloud", escalate: true, complexity: rt.complexity, slot: rt.slot, confidence: 0.15, reason: "local_refusal" };
  }
  if (rt.cloud_recommended && mode !== "exec") {
    return { route: "cloud", escalate: true, complexity: rt.complexity, slot: rt.slot, confidence: 0.35, reason: "heavy_task" };
  }
  if (mode !== "exec" && ans.length < 8) {
    return { route: "cloud", escalate: true, complexity: rt.complexity, slot: rt.slot, confidence: 0.3, reason: "local_too_short" };
  }
  return { route: "local", escalate: false, complexity: rt.complexity, slot: rt.slot, confidence: 0.9, reason: "local_confident" };
}

const args = scriptArgs.slice(1);
const cmd = args[0] || "list";
const iniPath = std.getenv("LLM_MODELS_INI") || DEFAULT_INI;
const presets = parseModelsIni(iniPath);

if (cmd === "resolve") {
  const name = args[1] || "fast-1b";
  if (!/^[a-zA-Z0-9_.-]+$/.test(name)) errExit(`Invalid preset name: ${name}`, 2);
  const rawPreset = presets[name];
  if (!rawPreset) errExit(`Unknown preset: ${name}`, 2);
  const checked = validatePreset(rawPreset);
  if (!checked.valid) errExit(`Rejected preset '${name}': ${checked.reason}`, 2);
  console.log(JSON.stringify(checked));
} else if (cmd === "list") {
  const list = Object.values(presets).map(validatePreset);
  console.log(JSON.stringify({ max_models: 1, presets: list }, null, 2));
} else if (cmd === "route-task") {
  let mode = "ask";
  const qParts = [];
  for (let i = 1; i < args.length; i++) {
    if (args[i].startsWith("--mode=")) mode = args[i].slice(7);
    else qParts.push(args[i]);
  }
  console.log(JSON.stringify(routeTask(qParts.join(" "), mode)));
} else if (cmd === "assess") {
  let mode = "ask";
  let query = "";
  let answer = "";
  for (let i = 1; i < args.length; i++) {
    const a = args[i];
    if (a.startsWith("--mode=")) mode = a.slice(7);
    else if (a.startsWith("--query=")) query = a.slice(8);
    else if (a.startsWith("--answer=")) answer = a.slice(9);
    else if (a.startsWith("--answer-file=")) answer = std.loadFile(a.slice(14)) || "";
  }
  console.log(JSON.stringify(assessResponse(query, answer, mode)));
} else {
  errExit(`Unknown router command: ${cmd}`, 2);
}
