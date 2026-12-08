#!/data/data/com.termux/files/usr/bin/bash
# TDD: Gemini Decisions API (gemini-decision-1 v1beta/decisions) Pre-Router & System Triage
set -euo pipefail

TASKMGR_DIR="$HOME/taskmgr"
HYBRID_SH="$TASKMGR_DIR/lib/llm_hybrid.sh"
ROUTER_JS="$TASKMGR_DIR/lib/llm_router.js"
MICROAGY="$TASKMGR_DIR/bin/microagy"
ZEROG_BIN="$TASKMGR_DIR/bin/0g"
CODESPEAK_EXPORT="$TASKMGR_DIR/bin/agy-codespeak-export"
MOCK_LLAMA="$TASKMGR_DIR/tests/helpers/mock_llama_server.js"
TMP_BASE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
umask 077
TEST_DIR="$(mktemp -d "$TMP_BASE/test_decisions_api.XXXXXX")"

export TASKMGR_STATE_DIR="$TEST_DIR/state"
export ZEROG_CONFIG_DIR="$TEST_DIR/zerog_cfg"
export LLM_RUNTIME_DIR="$TEST_DIR/runtime"
export LLM_SOCK_PATH="$LLM_RUNTIME_DIR/llama.sock"
export LLM_LOCK_FILE="$LLM_RUNTIME_DIR/infer.lock"
export LLM_SLOT_SAVE_DIR="$TEST_DIR/slots"
export LLM_MODELS_INI="$TEST_DIR/models.ini"
export LLM_DEFAULT_MODEL="$TEST_DIR/fast1b.gguf"
export LLM_HYBRID_STATS_FILE="$LLM_RUNTIME_DIR/hybrid_stats.json"
export LLM_GEMINI_KEY_FILE="$ZEROG_CONFIG_DIR/gemini_api_key"
printf 'GGUF_DUMMY' > "$LLM_DEFAULT_MODEL"
printf 'MemTotal:        5567604 kB\nMemAvailable:    2400000 kB\n' > "$TEST_DIR/meminfo_ok"
export LLM_MEMINFO_PATH="$TEST_DIR/meminfo_ok"

cat << EOF > "$LLM_MODELS_INI"
[fast-1b]
model = $LLM_DEFAULT_MODEL
ctx-size = 6144
parallel = 2
kv-unified-per-slot = 3072
sleep-idle-seconds = 300
min-mem-mb = 1350
EOF

MOCK_DEC_PID=""
MOCK_LLAMA_PID=""
cleanup() {
  for p in "$MOCK_DEC_PID" "$MOCK_LLAMA_PID"; do
    if [[ -n "$p" ]] && kill -0 "$p" 2>/dev/null; then
      kill -TERM "$p" 2>/dev/null || true
      sleep 0.1
      kill -KILL "$p" 2>/dev/null || true
    fi
  done
  rm -rf "$TEST_DIR"
}
trap cleanup EXIT

PASS=0
FAIL=0
assert_ok() {
  local cond="$1" msg="$2"
  if eval "$cond"; then
    echo "✓ PASS: $msg"
    PASS=$((PASS + 1))
  else
    echo "✗ FAIL: $msg"
    FAIL=$((FAIL + 1))
  fi
}

echo "=== Gemini Decisions API (gemini-decision-1 v1beta) & Triage TDD Suite ==="

# 1. Start mock v1beta/decisions HTTP server on localhost ephemeral port
DEC_PORT_FILE="$TEST_DIR/dec.port"
DEC_LOG="$TEST_DIR/dec_reqs.jsonl"
DEC_MODE_FILE="$TEST_DIR/dec.mode"
printf 'preroute_local\n' > "$DEC_MODE_FILE"
cat << 'EOF' > "$TEST_DIR/mock_decisions_server.js"
const http = require("http");
const fs = require("fs");

const [portFile, logFile, modeFile] = process.argv.slice(2);
const server = http.createServer((req, res) => {
  let body = "";
  req.on("data", (c) => { body += c; });
  req.on("end", () => {
    let parsed = {};
    try { parsed = JSON.parse(body || "{}"); } catch {}
    const entry = {
      method: req.method,
      url: req.url,
      hasApiKeyHeader: Boolean(req.headers["x-goog-api-key"]),
      body: parsed
    };
    fs.appendFileSync(logFile, JSON.stringify(entry) + "\n");

    const mode = (fs.readFileSync(modeFile, "utf8") || "preroute_local").trim();
    if (mode === "fail_http") {
      res.writeHead(503, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ error: { message: "upstream unavailable" } }));
      return;
    }

    let answers = {};
    if (parsed.questions && parsed.questions.action_required) {
      const choiceKey = mode === "triage_kill" ? "kill_process" : (mode === "triage_ignore" ? "ignore" : "throttle_eco");
      answers = {
        action_required: {
          type: "choice",
          choice: choiceKey,
          probabilities: { ignore: 0.04, throttle_eco: 0.91, kill_process: 0.05 },
          confidence: 0.91
        },
        severity: {
          type: "score",
          score: 1.8,
          probabilities: { "0": 0.02, "1": 0.16, "2": 0.82 },
          confidence: 0.82
        }
      };
    } else if (parsed.questions && parsed.questions.target) {
      if (mode === "preroute_cloud") {
        answers = {
          target: { type: "choice", choice: "cloud_answer", probabilities: { local_kb: 0.05, local_agent: 0.03, cloud_answer: 0.92 }, confidence: 0.92 },
          shard: { type: "choice", choice: "termux", probabilities: { termux: 0.5 }, confidence: 0.5 }
        };
      } else {
        answers = {
          target: { type: "choice", choice: "local_kb", probabilities: { local_kb: 0.94, local_agent: 0.04, cloud_answer: 0.02 }, confidence: 0.94 },
          shard: { type: "choice", choice: "zerog", probabilities: { termux: 0.05, zerog: 0.90 }, confidence: 0.90 }
        };
      }
    }

    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({
      answers,
      usage: { total_input_tokens: 85, total_output_tokens: 0, total_tokens: 85 }
    }));
  });
});

server.listen(0, "127.0.0.1", () => {
  fs.writeFileSync(portFile, String(server.address().port));
});
EOF

node "$TEST_DIR/mock_decisions_server.js" "$DEC_PORT_FILE" "$DEC_LOG" "$DEC_MODE_FILE" &
MOCK_DEC_PID=$!
for _ in $(seq 1 30); do
  [[ -s "$DEC_PORT_FILE" ]] && break
  sleep 0.1
done
DEC_PORT="$(cat "$DEC_PORT_FILE")"
export LLM_DECISIONS_URL="http://127.0.0.1:${DEC_PORT}/v1beta/decisions"

# Mock llama-server & fake agy
LLAMA_LOG="$TEST_DIR/llama.jsonl"
LLAMA_SCRIPT="$TEST_DIR/llama_script.json"
cat << 'EOF' > "$LLAMA_SCRIPT"
[
  { "content": "Используйте 0g system eco или 0g system status в ZeroG.", "cache_n": 100, "prompt_n": 12, "pred_n": 10 },
  { "content": "Офлайн локальный ответ без облака.", "cache_n": 100, "prompt_n": 12, "pred_n": 10 }
]
EOF
mkdir -p "$LLM_RUNTIME_DIR"
chmod 700 "$LLM_RUNTIME_DIR"
node "$MOCK_LLAMA" --socket "$LLM_SOCK_PATH" --log "$LLAMA_LOG" --script "$LLAMA_SCRIPT" --slots-dir "$LLM_SLOT_SAVE_DIR" >"$TEST_DIR/llama.out" 2>&1 &
MOCK_LLAMA_PID=$!
for _ in $(seq 1 30); do
  [[ -S "$LLM_SOCK_PATH" ]] && curl -sf --unix-socket "$LLM_SOCK_PATH" http://localhost/health >/dev/null 2>&1 && break
  sleep 0.1
done

FAKE_AGY="$TEST_DIR/fake_agy"
AGY_COUNT_FILE="$TEST_DIR/agy_count"
printf '0\n' > "$AGY_COUNT_FILE"
cat << 'EOF' > "$FAKE_AGY"
#!/data/data/com.termux/files/usr/bin/bash
cnt="$(cat "$AGY_COUNT_FILE" 2>/dev/null || echo 0)"
printf '%s\n' $((cnt + 1)) > "$AGY_COUNT_FILE"
printf '%s\n' '{"conversation_id":"c1","status":"SUCCESS","response":"{\"route\":\"cloud\",\"confidence\":0.95,\"action\":\"answer\",\"reason\":\"decision1_cloud_route\",\"answer\":\"Теорема Пифагора: c^2 = a^2 + b^2.\"}","duration_seconds":0.4,"num_turns":1,"usage":{"input_tokens":120,"output_tokens":20,"total_tokens":140}}'
EOF
chmod +x "$FAKE_AGY"
export AGY_COUNT_FILE
export LLM_CLOUD_BIN="$FAKE_AGY"

# 2. Key storage security (0600, masked from READ/export, curl -K hides header from ps)
FAKE_KEY="AIzaSy""SyntheticTestDecisionKey000123456"
mkdir -p "$ZEROG_CONFIG_DIR"
if "$ZEROG_BIN" ai key --help >/dev/null 2>&1 || "$MICROAGY" key --help >/dev/null 2>&1; then
  printf '%s\n' "$FAKE_KEY" | "$ZEROG_BIN" ai key >/dev/null 2>&1 || true
  assert_ok "[ -s '$LLM_GEMINI_KEY_FILE' ] && [ \"\$(stat -c %a '$LLM_GEMINI_KEY_FILE')\" = '600' ]" "0g ai key persists API key with mode 0600"
else
  assert_ok "false" "0g ai key saves gemini_api_key with mode 0600"
fi
# Ensure file exists cleanly for remaining tests even during Red phase
install -m 600 /dev/null "$LLM_GEMINI_KEY_FILE"
printf '%s\n' "$FAKE_KEY" > "$LLM_GEMINI_KEY_FILE"

assert_ok "grep -q -- '--config' '$HYBRID_SH' && ! grep -q -- '-H \"x-goog-api-key' '$HYBRID_SH'" "llm_hybrid.sh passes x-goog-api-key via mode-0600 curl -K config (never on ps command line)"
assert_ok "bash -c 'source \"$MICROAGY\" --source-only && is_sensitive_path \"$LLM_GEMINI_KEY_FILE\"'" "microagy agent READ/WRITE sandbox blocks gemini_api_key"
assert_ok "node -e 'const fs=require(\"fs\"); const src=fs.readFileSync(process.argv[1],\"utf8\"); if(!src.includes(\"api_key\")) process.exit(1);' '$CODESPEAK_EXPORT'" "agy-codespeak-export guards *api_key* paths"

# 3. gemini-decision-1 pre-router -> local_kb (zerog shard, 0 agy --print calls)
DEC1_LOC="$(LLM_DAEMON=1 "$ZEROG_BIN" ai decide --json "проверить станцию" 2>/dev/null || true)"
assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.source!==\"local\"||r.shard!==\"zerog\"||r.decision1_pre_routed!==true||r.decision1_output_tokens!==0) throw 1;' \"\$DEC1_LOC\"" "gemini-decision-1 pre-router directs local_kb to exact shard (zerog) with 0 output tokens"
assert_ok "[ \"\$(cat "$AGY_COUNT_FILE")\" = \"0\" ] && grep -q 'local_kb' '$DEC_LOG' && grep -q '\"hasApiKeyHeader\":true' '$DEC_LOG'" "v1beta/decisions uses criteria dict + questions schema and avoids cloud generation"

# 4. gemini-decision-1 pre-router -> cloud_answer skips doomed 1B pass directly to agy --print
printf 'preroute_cloud\n' > "$DEC_MODE_FILE"
LLAMA_BEFORE="$(wc -l < "$LLAMA_LOG" 2>/dev/null || echo 0)"
DEC1_CLD="$(LLM_DAEMON=1 "$ZEROG_BIN" ai decide --json "докажи теорему Пифагора" 2>/dev/null || true)"
LLAMA_AFTER="$(wc -l < "$LLAMA_LOG" 2>/dev/null || echo 0)"
assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.source!==\"cloud\"||r.local_reason!==\"decision1_cloud_route\"||!r.answer.includes(\"a^2 + b^2\")) throw 1;' \"\$DEC1_CLD\"" "gemini-decision-1 cloud_answer escalates straight to agy --print without 1B drift"
assert_ok "[ \"\$LLAMA_BEFORE\" = \"\$LLAMA_AFTER\" ] && [ \"\$(cat "$AGY_COUNT_FILE")\" = \"1\" ]" "Direct cloud pre-route skips redundant llama-server Slot 0 inference"

# 5. System Triage (0g ai triage): CPU 95%, temp 78C -> throttle_eco -> safe 0g system eco suggestion
printf 'triage_eco\n' > "$DEC_MODE_FILE"
TRIAGE_IN="Нагрузка на процессор подскочила до 95%, температура чипа 78°C, активен фоновый процесс компиляции."
TRI_OUT="$(LLM_DAEMON=1 "$ZEROG_BIN" ai triage --json "$TRIAGE_IN" 2>/dev/null || true)"
assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.source!==\"gemini-decision-1\"||r.action_required!==\"throttle_eco\"||r.recommended_command!==\"0g system eco\"||r.applied!==false||r.total_output_tokens!==0) throw 1;' \"\$TRI_OUT\"" "0g ai triage classifies CPU 95% / 78C via gemini-decision-1 (v1beta/decisions) with 0 output tokens"
assert_ok "grep -q '\"action_required\"' '$DEC_LOG' && grep -q '\"criteria\"' '$DEC_LOG' && ! grep -q '\"options\"' '$DEC_LOG'" "triage sends fixed v1beta schema (questions + choice criteria dict, not options array)"

# Safe --apply executes eco throttling without killing PID 1 / shell
TRI_APPLY="$(LLM_DAEMON=1 "$ZEROG_BIN" ai triage --apply --json "$TRIAGE_IN" 2>/dev/null || true)"
assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.action_required!==\"throttle_eco\"||r.applied!==true) throw 1;' \"\$TRI_APPLY\"" "0g ai triage --apply executes 0g system eco safely when throttle_eco chosen"

# Offline / no-key triage graceful fallback + live auto-telemetry mode (no positional text)
TRI_OFF="$(SIMULATE_OFFLINE=1 LLM_DAEMON=1 "$ZEROG_BIN" ai triage --json "$TRIAGE_IN" 2>/dev/null || true)"
assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(r.fallback!==\"local_triage\"||r.action_required!==\"throttle_eco\"||!r.recommended_command.includes(\"eco\")) throw 1;' \"\$TRI_OFF\"" "Offline triage falls back cleanly to deterministic Termux heuristic"

TRI_LIVE="$(SIMULATE_OFFLINE=1 LLM_DAEMON=1 "$ZEROG_BIN" ai triage --json 2>/dev/null || true)"
assert_ok "qjs -e 'const r=JSON.parse(scriptArgs[0]); if(!r.input_summary||!r.action_required) throw 1;' \"\$TRI_LIVE\"" "0g ai triage auto-collects live Termux telemetry safely without SELinux crashes"

# 6. 0g system triage alias & help + MCP action
assert_ok "\"$ZEROG_BIN\" ai --help | grep -q 'triage' && \"$ZEROG_BIN\" system --help | grep -q 'triage'" "0g ai --help and 0g system --help document triage"

echo "------------------------------------------------------------"
echo "Gemini Decisions API TDD Results: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"

[ "$FAIL" -eq 0 ] || exit 1
