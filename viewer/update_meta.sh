#!/data/data/com.termux/files/usr/bin/bash
# Script to generate reports.json, logs.json, agents.json, taskmgr.json, and CodeSpeak snapshots for agent-viewer
set -e

VIEWER_DIR="$HOME/agent-viewer"
BRAIN_DIR="$HOME/.gemini/antigravity-cli/brain"
CLI_LOG_DIR="$HOME/.gemini/antigravity-cli/log"

mkdir -p "$VIEWER_DIR"
umask 077

# Ensure restricted directories exist (never expose raw directory symlinks for brain, cli-logs, or skills)
for sub in brain cli-logs skills; do
  if [ -L "$VIEWER_DIR/$sub" ]; then
    rm -f "$VIEWER_DIR/$sub"
  fi
  mkdir -p "$VIEWER_DIR/$sub"
done
ln -sfn "$HOME/GEMINI.md" "$VIEWER_DIR/GEMINI.md" 2>/dev/null || true

# 1, 2, 3, 5, 6. Generate reports.json, logs.json, latest.md, agents.json, and codespeak.json in one Node pass
CS_EXPORTER=""
if command -v agy-codespeak-export >/dev/null 2>&1; then
  CS_EXPORTER="agy-codespeak-export"
elif [ -x "$HOME/taskmgr/bin/agy-codespeak-export" ]; then
  CS_EXPORTER="$HOME/taskmgr/bin/agy-codespeak-export"
fi
if [ -n "$CS_EXPORTER" ]; then
  CS_STAMP="$HOME/.claude/.last_agy_export"
  if [ ! -f "$CS_STAMP" ] || [ ! -d "$HOME/.claude/projects" ] || [ -n "$(find "$BRAIN_DIR" -maxdepth 4 -type f -name 'transcript*.jsonl' -newer "$CS_STAMP" 2>/dev/null | head -n 1)" ]; then
    if "$CS_EXPORTER" >/dev/null 2>&1; then
      mkdir -p "$HOME/.claude" 2>/dev/null || true
      touch "$CS_STAMP" 2>/dev/null || true
    fi
  fi
fi

rm -f "$VIEWER_DIR/cli-logs"/*.log 2>/dev/null || true
node - "$VIEWER_DIR" "$BRAIN_DIR" "$CLI_LOG_DIR" "$HOME" "$HOME/.codespeak/cache/projects" <<'NODE_META_EOF'
const fs = require("node:fs");
const path = require("node:path");

const [viewerDir, brainDir, cliLogDir, homeDir, cacheDir] = process.argv.slice(2);

function stripCtrl(s) {
  return String(s || "").replace(/[\x00-\x1f]/g, " ").trim();
}

function formatMtime(ms) {
  const d = new Date(ms);
  const pad = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
}

function ensureSymlink(target, linkPath) {
  fs.mkdirSync(path.dirname(linkPath), { recursive: true });
  try {
    const cur = fs.readlinkSync(linkPath);
    if (cur === target) return;
  } catch {}
  try { fs.unlinkSync(linkPath); } catch {}
  try { fs.symlinkSync(target, linkPath); } catch {}
}

function extractTitle(filePath, fallback) {
  try {
    const fd = fs.openSync(filePath, "r");
    const buf = Buffer.alloc(2048);
    const bytes = fs.readSync(fd, buf, 0, buf.length, 0);
    fs.closeSync(fd);
    const lines = buf.toString("utf8", 0, bytes).split("\n").slice(0, 25);
    for (const line of lines) {
      if (line.startsWith("# ")) {
        const clean = line.slice(2).replace(/[\r"]/g, "").trim();
        if (clean) return stripCtrl(clean);
      }
    }
  } catch {}
  return stripCtrl(fallback);
}

function writeAtomicJson(filePath, obj) {
  const tmp = `${filePath}.tmp.${process.pid}`;
  fs.writeFileSync(tmp, JSON.stringify(obj, null, 2) + "\n", { mode: 0o600 });
  fs.renameSync(tmp, filePath);
}

// Walk brainDir excluding scratch and .system_generated
const mdFiles = [];
function walkBrain(dir) {
  let entries;
  try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
  for (const ent of entries) {
    if (ent.name === "scratch" || ent.name === ".system_generated") continue;
    const full = path.join(dir, ent.name);
    if (ent.isDirectory()) {
      walkBrain(full);
    } else if (ent.isFile() && ent.name.endsWith(".md")) {
      try {
        const st = fs.statSync(full);
        mdFiles.push({
          fpath: full,
          relpath: "brain/" + path.relative(brainDir, full).split(path.sep).join("/"),
          fname: ent.name,
          mtimeMs: st.mtimeMs,
          size: st.size
        });
      } catch {}
    }
  }
}
if (fs.existsSync(brainDir)) walkBrain(brainDir);
mdFiles.sort((a, b) => b.mtimeMs - a.mtimeMs);

// 1. reports.json + individual symlinks
const reports = [];
for (const item of mdFiles) {
  ensureSymlink(item.fpath, path.join(viewerDir, item.relpath));
  item.title = extractTitle(item.fpath, item.fname);
  reports.push({
    title: item.title,
    filename: item.fname,
    url: item.relpath,
    mtime: formatMtime(item.mtimeMs),
    size: item.size
  });
}
writeAtomicJson(path.join(viewerDir, "reports.json"), reports);

// 2. logs.json + individual cli-log symlinks
const logs = [];
if (fs.existsSync(path.join(viewerDir, "darkhttpd.log"))) {
  logs.push({ name: "Web Server (darkhttpd.log)", url: "darkhttpd.log" });
}
if (fs.existsSync(cliLogDir)) {
  const cliLogs = [];
  try {
    for (const ent of fs.readdirSync(cliLogDir, { withFileTypes: true })) {
      if (ent.isFile() && ent.name.startsWith("cli-") && ent.name.endsWith(".log")) {
        const full = path.join(cliLogDir, ent.name);
        try {
          cliLogs.push({ name: ent.name, full, mtimeMs: fs.statSync(full).mtimeMs });
        } catch {}
      }
    }
  } catch {}
  cliLogs.sort((a, b) => b.mtimeMs - a.mtimeMs);
  for (const cl of cliLogs.slice(0, 5)) {
    ensureSymlink(cl.full, path.join(viewerDir, "cli-logs", cl.name));
    logs.push({ name: `CLI Log (${cl.name})`, url: `cli-logs/${cl.name}` });
  }
}
writeAtomicJson(path.join(viewerDir, "logs.json"), logs);

// 3. latest.md
if (mdFiles.length > 0) {
  const latestItem = mdFiles[0];
  const latestLink = path.join(viewerDir, "latest.md");
  let curLinkMtime = 0;
  try {
    if (fs.lstatSync(latestLink).isSymbolicLink() && fs.existsSync(latestLink)) {
      curLinkMtime = fs.lstatSync(latestLink).mtimeMs;
    }
  } catch {}
  if (latestItem.mtimeMs >= curLinkMtime) {
    ensureSymlink(latestItem.fpath, latestLink);
    try {
      const nowSec = Date.now() / 1000;
      fs.lutimesSync(latestLink, nowSec, nowSec);
    } catch {}
  }
}

// 5. agents.json
const agentEntries = [];
const instrDefs = [
  ["GEMINI.md", "Termux & Android Execution Guidelines", "Mandatory environment guidelines and rules for Termux on Android", "user"],
  ["CLAUDE.md", "Claude Code Instructions", "Project guidance for Claude Code", "project"],
  ["AGENTS.md", "Agent Guidelines", "Guidance and rules for agents", "project"]
];
for (const [fname, title, desc, scope] of instrDefs) {
  const fp = path.join(homeDir, fname);
  if (fs.existsSync(fp)) {
    agentEntries.push({
      kind: "instructions",
      title,
      description: desc,
      path: fname,
      group: "System Instructions",
      scope,
      modified: Math.floor(fs.statSync(fp).mtimeMs),
      unread: false,
      isNew: false
    });
  }
}

const skillsRoot = path.join(homeDir, ".agents", "skills");
if (fs.existsSync(skillsRoot)) {
  let skillDirs = [];
  try { skillDirs = fs.readdirSync(skillsRoot, { withFileTypes: true }); } catch {}
  for (const ent of skillDirs) {
    if (!ent.isDirectory()) continue;
    const sname = ent.name;
    const sfile = path.join(skillsRoot, sname, "SKILL.md");
    if (!fs.existsSync(sfile)) continue;
    ensureSymlink(sfile, path.join(viewerDir, "skills", sname, "SKILL.md"));
    let stitle = sname;
    let sdesc = `Agent skill: ${sname}`;
    try {
      const raw = fs.readFileSync(sfile, "utf8");
      const fm = raw.match(/^---\r?\n([\s\S]*?)\r?\n---/);
      if (fm) {
        const nm = fm[1].match(/^name:[ \t]*(.+)$/m);
        const dm = fm[1].match(/^description:[ \t]*(.+)$/m);
        if (nm && nm[1].trim()) stitle = stripCtrl(nm[1]);
        if (dm && dm[1].trim()) sdesc = stripCtrl(dm[1]);
      }
    } catch {}
    agentEntries.push({
      kind: "skill",
      title: stitle,
      description: sdesc,
      path: `skills/${sname}/SKILL.md`,
      group: "Skills",
      scope: "plugin",
      modified: Math.floor(fs.statSync(sfile).mtimeMs),
      unread: false,
      isNew: false
    });
  }
}

for (const item of mdFiles.slice(0, 30)) {
  agentEntries.push({
    kind: "plan",
    title: item.title,
    description: `Artifact: ${item.fname}`,
    path: item.relpath,
    group: "Plans & Artifacts",
    scope: "project",
    modified: Math.floor(item.mtimeMs),
    unread: false,
    isNew: false
  });
}

writeAtomicJson(path.join(viewerDir, "agents.json"), {
  enabled: true,
  entries: agentEntries
});

function topWordsFromFreq(freqObj) {
  return Object.entries(freqObj || {})
    .sort((a, b) => b[1] - a[1])
    .slice(0, 10)
    .map(([word, count]) => ({ word, count }));
}

async function probeHelper() {
  const ports = [54321, 54322, 54323, 54324, 54325];
  const probes = await Promise.all(ports.map(async (port) => {
    try {
      const [pRes, sRes] = await Promise.all([
        fetch(`http://127.0.0.1:${port}/api/v2/projects`, { signal: AbortSignal.timeout(250) }),
        fetch(`http://127.0.0.1:${port}/api/v2/scan/status`, { signal: AbortSignal.timeout(250) })
      ]);
      if (!pRes.ok || !sRes.ok) return null;
      const [projects, scanStatus] = await Promise.all([pRes.json(), sRes.json()]);
      if (!Array.isArray(projects)) return null;
      await Promise.all(projects.map(async (p) => {
        try {
          const wRes = await fetch(`http://127.0.0.1:${port}/api/v2/projects/${encodeURIComponent(p.path)}/words`, { signal: AbortSignal.timeout(250) });
          if (wRes.ok) {
            const w = await wRes.json();
            p.topWords = topWordsFromFreq(w.freq);
          }
        } catch {}
      }));
      return { port, projects, scanStatus };
    } catch {
      return null;
    }
  }));
  return probes.find((x) => x !== null) || null;
}

(async () => {
  const live = await probeHelper();
  if (live) {
    writeAtomicJson(path.join(viewerDir, "codespeak.json"), {
      helperRunning: true,
      port: live.port,
      appUrl: `https://app.codespeak.dev/projects?helperPort=${live.port}&source=npx`,
      scanStatus: live.scanStatus,
      projects: live.projects
    });
    return;
  }

  const projects = [];
  if (cacheDir && fs.existsSync(cacheDir)) {
    try {
      for (const ent of fs.readdirSync(cacheDir, { withFileTypes: true })) {
        if (!ent.isDirectory()) continue;
        const pDir = path.join(cacheDir, ent.name);
        const idxFile = path.join(pDir, "index.json");
        if (!fs.existsSync(idxFile)) continue;
        try {
          const idx = JSON.parse(fs.readFileSync(idxFile, "utf8"));
          if (!idx || !idx.path) continue;
          const wordsFile = path.join(pDir, "words.json");
          if (fs.existsSync(wordsFile)) {
            try {
              idx.topWords = topWordsFromFreq(JSON.parse(fs.readFileSync(wordsFile, "utf8")).freq);
            } catch {}
          }
          projects.push(idx);
        } catch {}
      }
    } catch {}
  }
  projects.sort((a, b) => String(a.path).localeCompare(String(b.path)));
  const totalSessions = projects.reduce((sum, p) => sum + (p.sessionCount || 0), 0);
  writeAtomicJson(path.join(viewerDir, "codespeak.json"), {
    helperRunning: false,
    port: 54321,
    appUrl: "https://app.codespeak.dev/projects?helperPort=54321&source=npx",
    scanStatus: {
      phase: projects.length > 0 ? "cached" : "offline",
      sessionsTotal: totalSessions,
      sessionsParsed: totalSessions,
      projectCount: projects.length
    },
    projects
  });
})();
NODE_META_EOF

# 4. Update taskmgr.json snapshot
if command -v tm >/dev/null 2>&1; then
  tm export "$VIEWER_DIR/taskmgr.json" >/dev/null 2>&1 || true
fi

# 7. Generate validated CodeSpeak specs index only when missing or specs changed
SPECS_BIN="$HOME/taskmgr/bin/agy-codespeak-specs"
SPECS_OUT="$VIEWER_DIR/codespeak_specs.json"
if [ -x "$SPECS_BIN" ]; then
  if [ ! -s "$SPECS_OUT" ] || [ ! -d "$VIEWER_DIR/_specs" ] || [ -n "$(find "$HOME/taskmgr/specs" "$HOME/poco-mcp/specs" "$HOME/agent-viewer/specs" "$HOME/zerog-termux/specs" "$HOME/taskmgr/codespeak.json" "$HOME/poco-mcp/codespeak.json" "$HOME/zerog-termux/codespeak.json" -maxdepth 2 -type f -newer "$SPECS_OUT" 2>/dev/null | head -n 1)" ]; then
    "$SPECS_BIN" --index-json="$SPECS_OUT" --publish-dir="$VIEWER_DIR/_specs" >/dev/null 2>&1 || true
  fi
fi

echo "{}"
