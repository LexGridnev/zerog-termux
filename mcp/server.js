import * as std from "qjs:std";

const HOME = std.getenv("HOME") || "/data/data/com.termux/files/home";
const PREFIX = std.getenv("PREFIX") || "/data/data/com.termux/files/usr";

function runCommand(cmd) {
  const pipe = std.popen(`taskset -c 6,7 sh -c ${shellEscape(cmd)} </dev/null 2>&1`, "r");
  if (!pipe) return "";
  const out = pipe.readAsString();
  pipe.close();
  return out ? out.trim() : "";
}

function shellEscape(arg) {
  return "'" + String(arg || "").replace(/'/g, "'\\''") + "'";
}

function isValidTaskName(name) {
  const s = String(name || "");
  return /^[a-zA-Z0-9][a-zA-Z0-9_.-]*$/.test(s) && !s.includes("..");
}

function isSensitivePath(rawPath) {
  const raw = String(rawPath || "").trim();
  if (!raw || raw.includes("..") || /[\x00-\x1f]/.test(raw)) return true;
  const checkStr = (p) => {
    let norm = String(p || "").replace(/\\/g, "/").replace(/\/+/g, "/").toLowerCase();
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
  };
  if (checkStr(raw)) return true;
  const expanded = raw.startsWith("~/") ? `${HOME}/${raw.slice(2)}` : raw;
  const canon = runCommand(`realpath -m -- ${shellEscape(expanded)} 2>/dev/null || true`);
  return Boolean(canon && checkStr(canon));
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

const TOOLS = [
  {
    name: "poco_system_vitals",
    description:
      "Get live POCO X4 Pro (Termux) system vitals: RAM usage, storage ($HOME), uptime, Android Phantom Process Killer slots (N/32), AGY CLI health, and active background tasks.",
    inputSchema: {
      type: "object",
      properties: {},
      additionalProperties: false
    }
  },
  {
    name: "poco_doctor",
    description:
      "Run AGY Doctor diagnostics, cleanup stale agy.*.old binaries (~180MB) and old logs, or repair Termux shims and HyperOS wake-lock.",
    inputSchema: {
      type: "object",
      properties: {
        action: {
          type: "string",
          enum: ["status", "clean", "fix", "json"],
          description: "Action to execute: status (default), clean, fix, or json"
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "poco_tasks",
    description:
      "Manage supervised background tasks in Termux via Task Manager (tm): list jobs, run a background job, stop, restart, or read job logs.",
    inputSchema: {
      type: "object",
      properties: {
        action: {
          type: "string",
          enum: ["list", "run", "stop", "restart", "logs", "rm"],
          description: "Supervisor action to perform"
        },
        name: {
          type: "string",
          description: "Task name (required for run, stop, restart, logs, rm)"
        },
        command: {
          type: "string",
          description: "Shell command to execute in background (required when action is 'run')"
        }
      },
      required: ["action"],
      additionalProperties: false
    }
  },
  {
    name: "poco_processes",
    description:
      "List or search active Termux processes sorted by CPU, memory, or PID, or safely inspect a specific PID.",
    inputSchema: {
      type: "object",
      properties: {
        sort: {
          type: "string",
          enum: ["cpu", "mem", "pid"],
          description: "Sort order (default: cpu)"
        },
        filter: {
          type: "string",
          description: "Optional substring filter by process name or command"
        },
        limit: {
          type: "integer",
          description: "Maximum number of processes to return (default: 15)"
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "poco_brain_search",
    description:
      "Search across Antigravity brain artifacts (*.md) and conversation transcripts (transcript.jsonl) for a keyword or phrase.",
    inputSchema: {
      type: "object",
      properties: {
        query: {
          type: "string",
          description: "Keyword or regex pattern to search in brain artifacts and transcripts"
        },
        limit: {
          type: "integer",
          description: "Maximum matches to return (default: 10)"
        }
      },
      required: ["query"],
      additionalProperties: false
    }
  },
  {
    name: "poco_viewer_sync",
    description:
      "Synchronize Agent Viewer PWA metadata (reports.json, logs.json, agents.json, taskmgr.json) and ensure darkhttpd web server is running on port 8080.",
    inputSchema: {
      type: "object",
      properties: {},
      additionalProperties: false
    }
  },
  {
    name: "poco_hw_boost",
    description:
      "Inspect and activate POCO SoC hardware acceleration (Snapdragon Kryo 660 Gold Cortex-A78 cluster pinning, Hexagon 686 cDSP/NPU status, Adreno 619 OpenCL/Vulkan drivers, ARMv8.2 asimddp DotProd) and run a live Silver vs Gold speedup benchmark.",
    inputSchema: {
      type: "object",
      properties: {
        benchmark: {
          type: "boolean",
          description: "Set true to run a live Silver vs Gold core speedup benchmark"
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "poco_local_ai",
    description:
      "Query the local offline Google Gemma-3-1B-IT assistant or delegate multi-step tasks to specialized local-LLM ReAct agents (0g ai agent / spawn) on Kryo Gold cores to save cloud tokens.",
    inputSchema: {
      type: "object",
      properties: {
        action: {
          type: "string",
          enum: ["status", "route", "ask", "decide", "triage", "roles", "agent", "spawn"],
          description:
            "Action: status (check model & caches), route (test shard router), ask (fast cached Q&A), decide (Local-First decision with Decision-1 & agy --print escalation), triage (CPU/thermal incident triage via gemini-decision-1), roles (list local agent roles), agent (run synchronous local ReAct agent), or spawn (run background local agent)"
        },
        query: {
          type: "string",
          description: "Question or goal for route / ask / agent / spawn actions"
        },
        role: {
          type: "string",
          enum: ["general", "researcher", "sysadmin", "coder", "auditor"],
          description: "Specialized local agent role for agent / spawn actions (default: general; researcher is read-only)"
        },
        max_steps: {
          type: "integer",
          description: "Maximum ReAct steps for agent / spawn actions (default: 3)"
        },
        name: {
          type: "string",
          description: "Task name when action is spawn (e.g. 'log-scan')"
        }
      },
      additionalProperties: false
    }
  },
  {
    name: "poco_notebooklm",
    description:
      "Interact with NotebookLM hub 'ZeroG & AGY — Bridge & LoRA Hub' (6f8a3342-f7cb-40e1-981d-780044977863) via Zero-Bloat QuickJS + curl client: check status, list sources, push sanitized Markdown reports, or pull specs.",
    inputSchema: {
      type: "object",
      properties: {
        action: {
          type: "string",
          enum: ["status", "sources", "push", "pull"],
          description: "Action: status, sources, push (upload report with secret redaction), or pull (extract spec/source text)"
        },
        file: {
          type: "string",
          description: "Local Markdown/text file path to upload (required when action is 'push')"
        },
        title: {
          type: "string",
          description: "Source title for push or pull"
        },
        source: {
          type: "string",
          description: "Source name to pull (alias for title when action is 'pull')"
        },
        out: {
          type: "string",
          description: "Optional local file path to save pulled content (mode 0600)"
        },
        notebook: {
          type: "string",
          description: "Optional NotebookLM notebook ID (default: 6f8a3342-f7cb-40e1-981d-780044977863)"
        }
      },
      required: ["action"],
      additionalProperties: false
    }
  },
  {
    name: "poco_code_grep",
    description:
      "Safe bounded regex/text search across $HOME project files via QuickJS (agent_obs.js): excludes node_modules/.git/secrets, compresses ~/ paths, supports surrounding context lines, and reports hidden match counts.",
    inputSchema: {
      type: "object",
      properties: {
        pattern: {
          type: "string",
          description: "Regex or text pattern to search (e.g. 'function executeTool')"
        },
        path: {
          type: "string",
          description: "Project directory or file inside $HOME (default: $HOME)"
        },
        context: {
          type: "integer",
          description: "Number of surrounding context lines 0..5 (default: 0)"
        },
        max_lines: {
          type: "integer",
          description: "Maximum output lines to return 1..120 (default: 40)"
        }
      },
      required: ["pattern"],
      additionalProperties: false
    }
  }
];

const RESOURCES = [
  {
    uri: "poco://vitals",
    name: "POCO System Vitals & AGY Health",
    description: "Live JSON snapshot of RAM, Storage, Phantom Processes (N/32), AGY Health, and processes",
    mimeType: "application/json"
  },
  {
    uri: "poco://reports",
    name: "Agent Viewer Reports Index",
    description: "List of all Markdown reports and artifacts in brain",
    mimeType: "application/json"
  },
  {
    uri: "poco://agents",
    name: "Agent Workspace Registry",
    description: "Instructions, Skills, and Plans registered in Agent Viewer",
    mimeType: "application/json"
  }
];

function executeTool(rawName, args) {
  const name = String(rawName || "").replace(/^zerog_/, "poco_");
  const a = args || {};
  switch (name) {
    case "poco_system_vitals": {
      runCommand(`"${HOME}/taskmgr/bin/tm" export "${HOME}/agent-viewer/taskmgr.json"`);
      const data = std.loadFile(`${HOME}/agent-viewer/taskmgr.json`) || "{}";
      return { content: [{ type: "text", text: data }], isError: false };
    }
    case "poco_doctor": {
      const act = ["status", "clean", "fix", "json"].includes(a.action) ? a.action : "status";
      const out = runCommand(`"${HOME}/taskmgr/bin/agy-doctor" ${act}`);
      return { content: [{ type: "text", text: out }], isError: false };
    }
    case "poco_tasks": {
      const validActions = ["list", "run", "stop", "restart", "logs", "rm"];
      const act = validActions.includes(a.action) ? a.action : "";
      if (!act) {
        return { content: [{ type: "text", text: `Invalid task action: ${a.action}` }], isError: true };
      }
      if (act !== "list" && !isValidTaskName(a.name)) {
        return { content: [{ type: "text", text: `Invalid task name: ${a.name || ""}` }], isError: true };
      }
      const tname = a.name ? shellEscape(a.name) : "";
      let cmd = `"${HOME}/taskmgr/bin/tm" tasks`;
      if (act === "run" && a.name && a.command) {
        cmd = `"${HOME}/taskmgr/bin/tm" run -- ${tname} -- ${shellEscape(a.command)}`;
      } else if (["stop", "restart", "logs", "rm"].includes(act) && a.name) {
        cmd = `"${HOME}/taskmgr/bin/tm" ${act} -- ${tname}`;
      }
      const out = runCommand(cmd);
      return { content: [{ type: "text", text: out || "(no output)" }], isError: false };
    }
    case "poco_processes": {
      const sort = ["cpu", "mem", "pid"].includes(a.sort) ? a.sort : "cpu";
      const limit = Number.isInteger(a.limit) && a.limit > 0 ? a.limit : 15;
      let cmd = `"${HOME}/taskmgr/bin/tm" ps --sort-by=${sort}`;
      if (a.filter) {
        cmd = `"${HOME}/taskmgr/bin/tm" ps --filter=${shellEscape(a.filter)}`;
      }
      const out = runCommand(`${cmd} | head -n ${limit + 1}`);
      return { content: [{ type: "text", text: out }], isError: false };
    }
    case "poco_brain_search": {
      const q = String(a.query || "").trim();
      const limit = Number.isInteger(a.limit) && a.limit > 0 ? a.limit : 10;
      if (!q) {
        return { content: [{ type: "text", text: "[]" }], isError: false };
      }
      const brainDir = `${HOME}/.gemini/antigravity-cli/brain`;
      const cmd = `grep -rnI -i -m 2 -e ${shellEscape(q)} "${brainDir}" 2>/dev/null | head -n ${limit}`;
      const raw = runCommand(cmd);
      const matches = raw
        ? raw.split("\n").map((line) => {
            const idx1 = line.indexOf(":");
            const idx2 = idx1 !== -1 ? line.indexOf(":", idx1 + 1) : -1;
            if (idx1 !== -1 && idx2 !== -1) {
              return {
                file: line.substring(0, idx1).replace(brainDir + "/", ""),
                line: parseInt(line.substring(idx1 + 1, idx2), 10) || 1,
                snippet: redactSecrets(line.substring(idx2 + 1).trim().substring(0, 240))
              };
            }
            return { raw: redactSecrets(line.substring(0, 240)) };
          })
        : [];
      return {
        content: [{ type: "text", text: JSON.stringify({ query: q, count: matches.length, matches }, null, 2) }],
        isError: false
      };
    }
    case "poco_viewer_sync": {
      runCommand(`"${HOME}/agent-viewer/update_meta.sh"`);
      const check = runCommand(`curl -sf -o /dev/null -w "%{http_code}" -m 1 http://127.0.0.1:8080/`);
      if (check !== "200") {
        runCommand(
          `rm -f "${HOME}/agent-viewer/darkhttpd.pid" && darkhttpd "${HOME}/agent-viewer" --addr 127.0.0.1 --port 8080 --no-listing --daemon --pidfile "${HOME}/agent-viewer/darkhttpd.pid" --log "${HOME}/agent-viewer/darkhttpd.log"`
        );
      }
      return {
        content: [
          {
            type: "text",
            text: JSON.stringify(
              {
                status: "synced",
                url: "http://127.0.0.1:8080/",
                pwa_manifest: "http://127.0.0.1:8080/manifest.json"
              },
              null,
              2
            )
          }
        ],
        isError: false
      };
    }
    case "poco_hw_boost": {
      const flag = a.benchmark ? "" : "--status";
      const out = runCommand(`"${HOME}/taskmgr/bin/0g" boost ${flag}`);
      return {
        content: [{ type: "text", text: out }],
        isError: false
      };
    }
    case "poco_local_ai": {
      const act = ["status", "route", "ask", "decide", "triage", "roles", "agent", "spawn"].includes(a.action) ? a.action : "status";
      const q = a.query ? shellEscape(a.query) : "";
      const role = ["general", "researcher", "sysadmin", "coder", "auditor"].includes(a.role) ? a.role : "general";
      const steps = Number.isInteger(a.max_steps) && a.max_steps > 0 && a.max_steps <= 10 ? a.max_steps : 3;
      if (act === "spawn" && a.name && !isValidTaskName(a.name)) {
        return { content: [{ type: "text", text: `Invalid task name: ${a.name}` }], isError: true };
      }
      const tname = a.name ? shellEscape(a.name) : "'worker'";
      let cmd = `"${HOME}/taskmgr/bin/microagy" --status`;
      if (act === "route" && q) {
        cmd = `"${HOME}/taskmgr/bin/microagy" --route -- ${q}`;
      } else if (act === "ask" && q) {
        cmd = `"${HOME}/taskmgr/bin/microagy" --max-tokens=80 -- ${q}`;
      } else if (act === "decide" && q) {
        cmd = `"${HOME}/taskmgr/bin/microagy" decide --json -- ${q}`;
      } else if (act === "triage") {
        cmd = q
          ? `"${HOME}/taskmgr/bin/microagy" triage --json -- ${q}`
          : `"${HOME}/taskmgr/bin/microagy" triage --json`;
      } else if (act === "roles") {
        cmd = `"${HOME}/taskmgr/bin/microagy" roles`;
      } else if (act === "agent" && q) {
        cmd = `"${HOME}/taskmgr/bin/microagy" agent --auto --role=${role} --max-steps=${steps} -- ${q}`;
      } else if (act === "spawn" && q) {
        cmd = `"${HOME}/taskmgr/bin/microagy" spawn --role=${role} --max-steps=${steps} -- ${tname} ${q}`;
      }
      const out = runCommand(cmd);
      return {
        content: [{ type: "text", text: out }],
        isError: false
      };
    }
    case "poco_notebooklm": {
      const validActions = ["status", "sources", "push", "pull"];
      const act = validActions.includes(a.action) ? a.action : "";
      if (!act) {
        return { content: [{ type: "text", text: `Invalid NotebookLM action: ${a.action}` }], isError: true };
      }
      if (a.notebook && !/^[a-zA-Z0-9_-]{8,128}$/.test(String(a.notebook))) {
        return { content: [{ type: "text", text: `Invalid notebook ID: ${a.notebook}` }], isError: true };
      }
      const nbFlag = a.notebook ? ` --notebook=${shellEscape(a.notebook)}` : "";
      const nlmCmd = `qjs -m "${HOME}/taskmgr/lib/nlm_client.js"`;
      let cmd = `${nlmCmd} ${act}${nbFlag}`;

      if (act === "push") {
        if (!a.file || isSensitivePath(a.file)) {
          return { content: [{ type: "text", text: `Blocked sensitive or empty file path: ${a.file || ""}` }], isError: true };
        }
        const titleFlag = a.title ? ` --title=${shellEscape(a.title)}` : "";
        cmd = `${nlmCmd} push${nbFlag}${titleFlag} -- ${shellEscape(a.file)}`;
      } else if (act === "pull") {
        const srcName = a.source || a.title || "";
        if (!srcName) {
          return { content: [{ type: "text", text: "Missing required 'source' or 'title' for pull action" }], isError: true };
        }
        if (a.out && isSensitivePath(a.out)) {
          return { content: [{ type: "text", text: `Blocked sensitive output path: ${a.out}` }], isError: true };
        }
        const outFlag = a.out ? ` --out=${shellEscape(a.out)}` : "";
        cmd = `${nlmCmd} pull${nbFlag} --source=${shellEscape(srcName)}${outFlag}`;
      }
      const out = runCommand(cmd);
      return {
        content: [{ type: "text", text: out || "(no output)" }],
        isError: out.startsWith("ERROR:")
      };
    }
    case "poco_code_grep": {
      const pat = String(a.pattern || "").trim();
      if (!pat) {
        return { content: [{ type: "text", text: "Ошибка: не указан pattern для поиска" }], isError: true };
      }
      const targetPath = a.path ? String(a.path).trim() : HOME;
      const ctx = Number.isInteger(a.context) && a.context >= 0 && a.context <= 5 ? a.context : 0;
      const maxLines = Number.isInteger(a.max_lines) && a.max_lines > 0 && a.max_lines <= 120 ? a.max_lines : 40;
      const cmd = `qjs -m "${HOME}/taskmgr/lib/agent_obs.js" grep --pattern=${shellEscape(pat)} --path=${shellEscape(targetPath)} --context=${ctx} --max-lines=${maxLines}`;
      const out = runCommand(cmd);
      return {
        content: [{ type: "text", text: out || "Ничего не найдено" }],
        isError: out.startsWith("Ошибка:") || out.startsWith("ERROR:")
      };
    }
    default:
      return {
        content: [{ type: "text", text: `Unknown tool: ${name}` }],
        isError: true
      };
  }
}

function readResource(uri) {
  if (uri === "poco://vitals") {
    runCommand(`"${HOME}/taskmgr/bin/tm" export "${HOME}/agent-viewer/taskmgr.json"`);
    const text = std.loadFile(`${HOME}/agent-viewer/taskmgr.json`) || "{}";
    return [{ uri, mimeType: "application/json", text }];
  }
  if (uri === "poco://reports") {
    const text = std.loadFile(`${HOME}/agent-viewer/reports.json`) || "[]";
    return [{ uri, mimeType: "application/json", text }];
  }
  if (uri === "poco://agents") {
    const text = std.loadFile(`${HOME}/agent-viewer/agents.json`) || "{}";
    return [{ uri, mimeType: "application/json", text }];
  }
  throw new Error(`Resource not found: ${uri}`);
}

let useContentLengthFraming = false;

function utf8ByteLength(str) {
  let bytes = 0;
  for (let i = 0; i < str.length; i++) {
    const code = str.charCodeAt(i);
    if (code <= 0x7f) bytes += 1;
    else if (code <= 0x7ff) bytes += 2;
    else if (code >= 0xd800 && code <= 0xdfff) {
      bytes += 4;
      i++;
    } else bytes += 3;
  }
  return bytes;
}

function decodeUtf8(bytes, len) {
  let out = "";
  let i = 0;
  while (i < len) {
    const b0 = bytes[i++];
    if (b0 < 0x80) {
      out += String.fromCharCode(b0);
    } else if ((b0 & 0xe0) === 0xc0 && i < len) {
      const b1 = bytes[i++] & 0x3f;
      out += String.fromCharCode(((b0 & 0x1f) << 6) | b1);
    } else if ((b0 & 0xf0) === 0xe0 && i + 1 < len) {
      const b1 = bytes[i++] & 0x3f;
      const b2 = bytes[i++] & 0x3f;
      out += String.fromCharCode(((b0 & 0x0f) << 12) | (b1 << 6) | b2);
    } else if ((b0 & 0xf8) === 0xf0 && i + 2 < len) {
      const b1 = bytes[i++] & 0x3f;
      const b2 = bytes[i++] & 0x3f;
      const b3 = bytes[i++] & 0x3f;
      const cp = (((b0 & 0x07) << 18) | (b1 << 12) | (b2 << 6) | b3) - 0x10000;
      out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
    }
  }
  return out;
}

function sendResponse(obj) {
  const body = JSON.stringify(obj);
  if (useContentLengthFraming) {
    std.out.puts(`Content-Length: ${utf8ByteLength(body)}\r\n\r\n${body}`);
  } else {
    std.out.puts(body + "\n");
  }
  std.out.flush();
}

function handleRpcMessage(msg) {
  if (!msg || typeof msg !== "object") return;
  const { id, method, params } = msg;

  // Notifications have no id
  if (id === undefined || id === null) {
    return;
  }

  try {
    if (method === "initialize") {
      const clientProto = params?.protocolVersion || "2024-11-05";
      sendResponse({
        jsonrpc: "2.0",
        id,
        result: {
          protocolVersion: clientProto,
          capabilities: {
            tools: { listChanged: false },
            resources: { subscribe: false, listChanged: false }
          },
          serverInfo: {
            name: "poco-mcp",
            version: "1.0.0"
          }
        }
      });
    } else if (method === "ping") {
      sendResponse({ jsonrpc: "2.0", id, result: {} });
    } else if (method === "tools/list") {
      sendResponse({ jsonrpc: "2.0", id, result: { tools: TOOLS } });
    } else if (method === "tools/call") {
      const res = executeTool(params?.name, params?.arguments);
      sendResponse({ jsonrpc: "2.0", id, result: res });
    } else if (method === "resources/list") {
      sendResponse({ jsonrpc: "2.0", id, result: { resources: RESOURCES } });
    } else if (method === "resources/read") {
      const contents = readResource(params?.uri);
      sendResponse({ jsonrpc: "2.0", id, result: { contents } });
    } else if (method === "prompts/list") {
      sendResponse({ jsonrpc: "2.0", id, result: { prompts: [] } });
    } else {
      sendResponse({
        jsonrpc: "2.0",
        id,
        error: { code: -32601, message: `Method not found: ${method}` }
      });
    }
  } catch (err) {
    sendResponse({
      jsonrpc: "2.0",
      id,
      error: { code: -32603, message: String(err?.message || err) }
    });
  }
}

const MAX_CONTENT_LENGTH = 10 * 1024 * 1024;

// Main stdio loop supporting both JSONL and Content-Length headers
while (!std.in.eof()) {
  const line = std.in.getline();
  if (line === null) break;
  const trimmed = line.trim();
  if (!trimmed) continue;

  if (trimmed.toLowerCase().startsWith("content-length:")) {
    useContentLengthFraming = true;
    const len = parseInt(trimmed.split(":")[1].trim(), 10);
    // Read until empty header line
    while (!std.in.eof()) {
      const hline = std.in.getline();
      if (hline === null || hline.trim() === "") break;
    }
    if (len > 0 && len <= MAX_CONTENT_LENGTH) {
      const buf = new Uint8Array(len);
      let offset = 0;
      while (offset < len && !std.in.eof()) {
        const n = std.in.read(buf.buffer, offset, len - offset);
        if (n <= 0) break;
        offset += n;
      }
      if (offset > 0) {
        const jsonStr = decodeUtf8(buf, offset);
        try {
          handleRpcMessage(JSON.parse(jsonStr));
        } catch (_) {}
      }
    }
    continue;
  }

  if (trimmed.startsWith("{")) {
    try {
      handleRpcMessage(JSON.parse(trimmed));
    } catch (_) {}
  }
}
