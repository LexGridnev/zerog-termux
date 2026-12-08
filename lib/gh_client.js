import * as std from "qjs:std";

const HOME = std.getenv("HOME") || "/data/data/com.termux/files/home";
const TMPDIR = std.getenv("TMPDIR") || "/data/data/com.termux/files/usr/tmp";
const CONFIG_DIR = std.getenv("ZEROG_CONFIG_DIR") || `${HOME}/.config/zerog`;
const TOKEN_FILE = `${CONFIG_DIR}/github_token`;
const USER_FILE = `${CONFIG_DIR}/github_user`;
const OFFLINE_TEST = std.getenv("ZEROG_GH_OFFLINE_TEST") === "1";

function shQuote(s) {
  return "'" + String(s || "").replace(/'/g, "'\\''") + "'";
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

function isSensitivePath(filePath) {
  const raw = String(filePath || "").trim();
  if (isSensitivePathString(raw)) return true;
  const expanded = raw.startsWith("~/") ? `${HOME}/${raw.slice(2)}` : raw;
  const canon = runShell(`realpath -m -- ${shQuote(expanded)} 2>/dev/null || true`);
  if (canon && canon !== raw && isSensitivePathString(canon)) return true;
  return false;
}

function containsLeakedSecret(text) {
  if (typeof text !== "string" || !text) return false;
  return (
    /\bgithub_pat_[A-Za-z0-9_]{16,}\b/.test(text) ||
    /\bgh[pousr]_[A-Za-z0-9_]{16,}\b/.test(text) ||
    /\bAIza[0-9A-Za-z_-]{20,}\b/.test(text) ||
    /\bsk-[A-Za-z0-9_-]{20,}\b/.test(text) ||
    /\bya29\.[0-9A-Za-z_-]{15,}\b/.test(text) ||
    /\b(?:xox[baprs]-[A-Za-z0-9-]{10,}|hf_[A-Za-z0-9]{20,}|npm_[A-Za-z0-9]{20,})\b/.test(text) ||
    /Authorization:\s*Bearer\s+[A-Za-z0-9._-]{12,}/i.test(text) ||
    /\b(?:__Secure-)?(?:1PSID|3PSID|SAPISID)=[^;\s"']+/.test(text) ||
    /-----BEGIN [A-Z ]*PRIVATE KEY-----/.test(text)
  );
}

function runShell(cmd) {
  const pipe = std.popen(cmd + " </dev/null 2>&1", "r");
  if (!pipe) return "";
  const out = pipe.readAsString();
  pipe.close();
  return out ? out.trim() : "";
}

function getToken() {
  const envTok = std.getenv("GITHUB_TOKEN") || std.getenv("GH_TOKEN");
  if (envTok) return envTok.trim();
  const saved = std.loadFile(TOKEN_FILE);
  return saved ? saved.trim() : "";
}

function githubApi(method, endpoint, bodyObj) {
  const token = getToken();
  if (!token) {
    throw new Error("GitHub token not configured. Run: 0g gh token <YOUR_PAT>");
  }
  const url = endpoint.startsWith("https://api.github.com/") ? endpoint : `https://api.github.com${endpoint}`;
  if (!url.startsWith("https://api.github.com/") || url.includes("..")) {
    throw new Error("Invalid GitHub API endpoint.");
  }

  // Pre-create 0600 curl config file before writing token so secret is never world/group-readable
  const stamp = `${Date.now()}_${Math.floor(Math.random() * 100000)}`;
  const tmpCurlCfg = `${TMPDIR}/gh_curl_${stamp}.cfg`;
  let tmpPayload = "";
  let raw = "";
  try {
    const safeTok = token.replace(/[\r\n"\\]/g, "");
    runShell(`install -m 600 /dev/null ${shQuote(tmpCurlCfg)}`);
    const cf = std.open(tmpCurlCfg, "w");
    cf.puts(`header = "Accept: application/vnd.github+json"\n`);
    cf.puts(`header = "Authorization: Bearer ${safeTok}"\n`);
    cf.puts(`header = "X-GitHub-Api-Version: 2022-11-28"\n`);
    cf.close();

    let cmd = `curl -sS -X ${method} -K ${shQuote(tmpCurlCfg)}`;

    if (bodyObj !== undefined) {
      tmpPayload = `${TMPDIR}/gh_payload_${stamp}.json`;
      runShell(`install -m 600 /dev/null ${shQuote(tmpPayload)}`);
      const f = std.open(tmpPayload, "w");
      f.puts(JSON.stringify(bodyObj));
      f.close();
      cmd += ` -H "Content-Type: application/json" --data-binary @${shQuote(tmpPayload)}`;
    }
    cmd += ` ${shQuote(url)}`;
    raw = runShell(cmd);
  } finally {
    runShell(`rm -f ${shQuote(tmpCurlCfg)} ${tmpPayload ? shQuote(tmpPayload) : ""}`);
  }

  if (!raw || raw.trim() === "") {
    return { ok: true, status: 204 };
  }
  try {
    return JSON.parse(raw);
  } catch (_) {
    throw new Error(`Invalid JSON response from GitHub API: ${raw.substring(0, 200)}`);
  }
}

function pushSingleFile(repoTarget, localFile, remotePath, commitMsg) {
  if (isSensitivePath(localFile)) {
    throw new Error(`Refusing to push sensitive file '${localFile}'.`);
  }
  const cleanRemote = String(remotePath || "").trim();
  if (!cleanRemote || cleanRemote.includes("..") || /[?#\x00-\x1f]/.test(cleanRemote)) {
    throw new Error(`Invalid remote path '${remotePath}'.`);
  }
  const exists = runShell(`[ -f ${shQuote(localFile)} ] && [ -r ${shQuote(localFile)} ] && echo 1 || echo 0`);
  if (exists !== "1") {
    throw new Error(`Local file '${localFile}' does not exist or is unreadable.`);
  }
  const rawText = std.loadFile(localFile);
  if (rawText !== null && containsLeakedSecret(rawText)) {
    throw new Error(`Refusing to push '${localFile}': secret or token pattern detected in file content.`);
  }
  const b64 = runShell(`base64 -w 0 ${shQuote(localFile)} 2>/dev/null`);
  if (OFFLINE_TEST) {
    return {
      repo: repoTarget,
      path: cleanRemote,
      message: commitMsg,
      content_base64: b64
    };
  }
  const existing = githubApi("GET", `/repos/${repoTarget}/contents/${cleanRemote}`);
  const body = {
    message: commitMsg,
    content: b64
  };
  if (existing && existing.sha) {
    body.sha = existing.sha;
  }
  return githubApi("PUT", `/repos/${repoTarget}/contents/${cleanRemote}`, body);
}

function resolveRepoTarget(repoArg) {
  let repoTarget = String(repoArg || "").trim();
  if (!repoTarget) return "";
  if (repoTarget.includes("..")) {
    throw new Error(`Invalid repository target '${repoTarget}'.`);
  }
  if (!repoTarget.includes("/")) {
    const savedUser = (std.loadFile(USER_FILE) || "").trim();
    if (savedUser) {
      repoTarget = `${savedUser}/${repoTarget}`;
    } else if (!OFFLINE_TEST) {
      const u = githubApi("GET", "/user");
      if (u && u.login) repoTarget = `${u.login}/${repoTarget}`;
    } else {
      repoTarget = `local/${repoTarget}`;
    }
  }
  if (!/^[a-zA-Z0-9_.-]+\/[a-zA-Z0-9_.-]+$/.test(repoTarget)) {
    throw new Error(`Invalid repository target '${repoTarget}'. Expected owner/repo.`);
  }
  return repoTarget;
}

function showHelp() {
  std.out.puts(`Usage: 0g gh <command> [args...]

Zero-Git Native GitHub Client for Termux (powered by QuickJS + curl REST API).

Commands:
  0g gh token [--stdin | <PAT>]                 Save Personal Access Token (chmod 600) & verify
  0g gh whoami                                   Show authenticated GitHub account info
  0g gh status                                   Alias for 0g gh whoami
  0g gh repos                                    List your GitHub repositories
  0g gh create <name> [--public|--private]       Create a new repository on GitHub
                      [--desc "Description"]
  0g gh push <repo> <local_path> [remote_path]   Upload/commit file or directory via GitHub API
                    [commit_message]
  0g gh topics <repo> <topic1,topic2,...>        Set SEO topics on a GitHub repository
  0g gh meta <repo> [--desc "..."] [--url "..."] Update repository description & homepage URL
  0g gh release <repo> <tag> <title> <notes|@f>  Publish a GitHub Release (e.g. v1.0.0)
  0g gh delete <repo> --yes                      Permanently delete a GitHub repository
`);
}

const args = scriptArgs.slice(1);
const sub = args[0] || "help";

if (sub === "-h" || sub === "--help" || sub === "help") {
  showHelp();
  std.exit(0);
}

try {
  if (sub === "token" || sub === "login") {
    let pat = "";
    if (args[1] === "--stdin" || !args[1]) {
      pat = (std.in.getline() || "").trim();
    } else {
      pat = String(args[1]).trim();
      if (!OFFLINE_TEST) {
        std.err.puts("WARNING: Passing PAT as a CLI argument exposes it in shell history/ps. Prefer: 0g gh token --stdin\n");
      }
    }
    if (!pat) {
      std.err.puts("Usage: 0g gh token --stdin   (or: 0g gh token <PERSONAL_ACCESS_TOKEN>)\n");
      std.exit(1);
    }
    runShell(`mkdir -p ${shQuote(CONFIG_DIR)} && chmod 700 ${shQuote(CONFIG_DIR)} && install -m 600 /dev/null ${shQuote(TOKEN_FILE)}`);
    const f = std.open(TOKEN_FILE, "w");
    f.puts(pat.trim() + "\n");
    f.close();

    if (OFFLINE_TEST) {
      std.out.puts(`✓ Token saved securely to ${TOKEN_FILE} (mode 600)\n`);
      std.exit(0);
    }

    const user = githubApi("GET", "/user");
    if (user && user.login) {
      const uf = std.open(USER_FILE, "w");
      uf.puts(user.login + "\n");
      uf.close();
      std.out.puts(`✓ Token saved & verified! Connected to GitHub as @${user.login} (${user.name || "user"})\n`);
    } else {
      std.err.puts(`⚠ Token saved, but verification returned: ${user?.message || "unknown error"}\n`);
      std.exit(1);
    }
  } else if (sub === "status" || sub === "whoami") {
    const token = getToken();
    if (!token) {
      std.out.puts("GitHub Status: Not connected. Run: 0g gh token <YOUR_PAT>\n");
      std.exit(1);
    }
    if (OFFLINE_TEST) {
      std.out.puts(`✓ Token configured (${TOKEN_FILE})\n`);
      std.exit(0);
    }
    const user = githubApi("GET", "/user");
    if (user && user.login) {
      const uf = std.open(USER_FILE, "w");
      uf.puts(user.login + "\n");
      uf.close();
      std.out.puts(`=== [ZeroG GitHub Connection] ===\n`);
      std.out.puts(`• Account:      @${user.login}${user.name ? " (" + user.name + ")" : ""}\n`);
      std.out.puts(`• Profile URL:  ${user.html_url}\n`);
      std.out.puts(`• Public Repos: ${user.public_repos ?? 0} | Private Repos: ${user.total_private_repos ?? 0}\n`);
    } else {
      std.err.puts(`GitHub API Error: ${user?.message || "Unauthorized"}\n`);
      std.exit(1);
    }
  } else if (sub === "repos" || sub === "list") {
    const repos = githubApi("GET", "/user/repos?sort=updated&per_page=20");
    if (!Array.isArray(repos)) {
      std.err.puts(`GitHub API Error: ${repos?.message || "Failed to list repos"}\n`);
      std.exit(1);
    }
    std.out.puts(`=== [Recent GitHub Repositories (${repos.length})] ===\n`);
    for (const r of repos) {
      const vis = r.private ? "🔒 private" : "🌐 public ";
      std.out.puts(`${vis}  ${r.full_name} — ${r.html_url}\n`);
    }
  } else if (sub === "create") {
    const name = args[1];
    if (!name) {
      std.err.puts("Usage: 0g gh create <repo-name> [--public|--private] [--desc \"...\"]\n");
      std.exit(1);
    }
    let isPrivate = false;
    let desc = "ZeroG (0g) — Adaptive Termux + Google Antigravity Mobile AI Station";
    for (let i = 2; i < args.length; i++) {
      if (args[i] === "--private") isPrivate = true;
      else if (args[i] === "--public") isPrivate = false;
      else if (args[i] === "--desc" && args[i + 1]) {
        desc = args[++i];
      }
    }
    const payload = {
      name,
      description: desc,
      private: isPrivate,
      auto_init: true
    };
    if (OFFLINE_TEST) {
      std.out.puts(JSON.stringify(payload) + "\n");
      std.exit(0);
    }
    const created = githubApi("POST", "/user/repos", payload);
    if (created && created.html_url) {
      std.out.puts(`✓ Repository created: ${created.full_name}\n  URL: ${created.html_url}\n`);
    } else {
      std.err.puts(`GitHub Create Error: ${created?.message || JSON.stringify(created)}\n`);
      std.exit(1);
    }
  } else if (sub === "push") {
    const repoTarget = resolveRepoTarget(args[1]);
    const localPath = args[2];
    if (!repoTarget || !localPath) {
      std.err.puts("Usage: 0g gh push <owner/repo | repo> <local_path> [remote_path] [commit_msg]\n");
      std.exit(1);
    }

    const isDir = runShell(`[ -d ${shQuote(localPath)} ] && echo 1 || echo 0`) === "1";
    if (isDir) {
      const prefix = (args[3] || "").replace(/^\/+|\/+$/g, "");
      const commitMsg = args[4] || `Sync directory via ZeroG (0g gh)`;
      const rawFiles = runShell(
        `find ${shQuote(localPath)} -type f ! -name '*.old' ! -name '*.pid' ! -name '*.log' ! -name '.env*' ! -name '*token*' ! -name '*secret*' ! -name '*api_key*' ! -name 'auth.json' ! -name 'nlm_auth.json' ! -name 'rclone.conf' ! -name 'settings.json' ! -name 'mcp_config.json' ! -name '.netrc' ! -name '.git-credentials' ! -name 'id_rsa*' ! -name 'id_ed25519*' ! -name '*.key' ! -name '*.pem' ! -name '*.db*' ! -name '*.sqlite*' ! -name '*history.jsonl' ! -name 'transcript*' ! -path '*/.git/*' ! -path '*/.config/*' ! -path '*/.gemini/*' ! -path '*/.ssh/*' ! -path '*/.gnupg/*' ! -path '*/.termux/*' ! -path '*/.claude/*' ! -path '*/.codespeak/*' 2>/dev/null`
      );
      const basePrefix = localPath.replace(/\/+$/, "");
      const fileList = (rawFiles ? rawFiles.split("\n").filter(Boolean) : []).filter((f) => {
        const rel = f.substring(basePrefix.length + 1);
        return !isSensitivePath(rel) && !isSensitivePath(f);
      });
      const relList = fileList.map((f) => {
        const rel = f.substring(basePrefix.length + 1);
        return prefix ? `${prefix}/${rel}` : rel;
      });

      if (OFFLINE_TEST) {
        std.out.puts(JSON.stringify({ repo: repoTarget, mode: "directory", files: relList }) + "\n");
        std.exit(0);
      }

      let failedCount = 0;
      for (let i = 0; i < fileList.length; i++) {
        const res = pushSingleFile(repoTarget, fileList[i], relList[i], commitMsg);
        if (res && res.content && res.content.html_url) {
          std.out.puts(`✓ [${i + 1}/${fileList.length}] Pushed ${relList[i]}\n`);
        } else {
          failedCount++;
          std.err.puts(`✗ Failed ${relList[i]}: ${res?.message || "error"}\n`);
        }
      }
      std.exit(failedCount > 0 ? 1 : 0);
    }

    const remotePath = (args[3] || localPath.split("/").pop()).replace(/^\/+/, "");
    const commitMsg = args[4] || `Update ${remotePath} via ZeroG (0g gh)`;
    const res = pushSingleFile(repoTarget, localPath, remotePath, commitMsg);

    if (OFFLINE_TEST) {
      std.out.puts(JSON.stringify(res) + "\n");
      std.exit(0);
    }
    if (res && res.content && res.content.html_url) {
      std.out.puts(`✓ Pushed ${remotePath} -> ${res.content.html_url}\n`);
    } else {
      std.err.puts(`GitHub Push Error: ${res?.message || JSON.stringify(res)}\n`);
      std.exit(1);
    }
  } else if (sub === "topics") {
    const repoTarget = resolveRepoTarget(args[1]);
    const rawTopics = args.slice(2).join(",");
    if (!repoTarget || !rawTopics) {
      std.err.puts("Usage: 0g gh topics <owner/repo | repo> <topic1,topic2,...>\n");
      std.exit(1);
    }
    const names = rawTopics
      .split(",")
      .map((t) => t.trim().toLowerCase())
      .filter(Boolean);
    if (OFFLINE_TEST) {
      std.out.puts(JSON.stringify({ repo: repoTarget, names }) + "\n");
      std.exit(0);
    }
    const res = githubApi("PUT", `/repos/${repoTarget}/topics`, { names });
    if (res && Array.isArray(res.names)) {
      std.out.puts(`✓ Repository topics updated (${res.names.length}): ${res.names.join(", ")}\n`);
    } else {
      std.err.puts(`GitHub Topics Error: ${res?.message || JSON.stringify(res)}\n`);
      std.exit(1);
    }
  } else if (sub === "meta") {
    const repoTarget = resolveRepoTarget(args[1]);
    if (!repoTarget) {
      std.err.puts("Usage: 0g gh meta <owner/repo | repo> [--desc \"...\"] [--url \"...\"]\n");
      std.exit(1);
    }
    const payload = {};
    for (let i = 2; i < args.length; i++) {
      if (args[i] === "--desc" && args[i + 1]) payload.description = args[++i];
      else if (args[i] === "--url" && args[i + 1]) payload.homepage = args[++i];
    }
    if (OFFLINE_TEST) {
      std.out.puts(JSON.stringify({ repo: repoTarget, ...payload }) + "\n");
      std.exit(0);
    }
    const res = githubApi("PATCH", `/repos/${repoTarget}`, payload);
    if (res && res.full_name) {
      std.out.puts(`✓ Repository metadata updated for ${res.full_name}\n`);
    } else {
      std.err.puts(`GitHub Meta Error: ${res?.message || JSON.stringify(res)}\n`);
      std.exit(1);
    }
  } else if (sub === "release") {
    const repoTarget = resolveRepoTarget(args[1]);
    const tagName = args[2];
    const relTitle = args[3] || tagName;
    let bodyText = args[4] || `Release ${tagName}`;
    if (!repoTarget || !tagName) {
      std.err.puts("Usage: 0g gh release <owner/repo | repo> <tag> [title] [notes_or_@filepath]\n");
      std.exit(1);
    }
    if (bodyText.startsWith("@")) {
      const notePath = bodyText.substring(1);
      if (isSensitivePath(notePath)) {
        throw new Error(`Refusing to read sensitive file '${notePath}' for release notes.`);
      }
      const loaded = std.loadFile(notePath);
      if (loaded !== null) bodyText = loaded;
    }
    const payload = {
      tag_name: tagName,
      name: relTitle,
      body: bodyText,
      draft: false,
      prerelease: false,
      generate_release_notes: false
    };
    if (OFFLINE_TEST) {
      std.out.puts(JSON.stringify({ repo: repoTarget, ...payload }) + "\n");
      std.exit(0);
    }
    const res = githubApi("POST", `/repos/${repoTarget}/releases`, payload);
    if (res && res.html_url) {
      std.out.puts(`✓ Release published: ${res.name} (${res.tag_name})\n  URL: ${res.html_url}\n`);
    } else {
      std.err.puts(`GitHub Release Error: ${res?.message || JSON.stringify(res)}\n`);
      std.exit(1);
    }
  } else if (sub === "delete" || sub === "rm") {
    const repoTarget = resolveRepoTarget(args[1]);
    const confirmed = args.includes("--yes") || args.includes("-y");
    if (!repoTarget || !confirmed) {
      std.err.puts("Usage: 0g gh delete <owner/repo | repo> --yes\n");
      std.exit(1);
    }
    if (OFFLINE_TEST) {
      std.out.puts(JSON.stringify({ repo: repoTarget, action: "DELETE" }) + "\n");
      std.exit(0);
    }
    const res = githubApi("DELETE", `/repos/${repoTarget}`);
    if (res && res.ok) {
      std.out.puts(`✓ Repository deleted: ${repoTarget}\n`);
    } else {
      std.err.puts(`GitHub Delete Error (${repoTarget}): ${res?.message || JSON.stringify(res)}\n`);
      std.exit(1);
    }
  } else {
    showHelp();
    std.exit(1);
  }
} catch (err) {
  std.err.puts(`Error: ${err.message || err}\n`);
  std.exit(1);
}
