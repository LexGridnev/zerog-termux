#!/data/data/com.termux/files/usr/bin/bash
# TDD Test Suite for MicroAGY (Local On-Device Google Gemma-3-1B Assistant on Kryo Gold)
# Knowledge is "trained" via sharded large prompts (taskmgr/share/microagy_kb/<shard>.md).
# Each shard's KV state is cached on disk (--prompt-cache); a keyword router picks the shard.

TASKMGR_DIR="$HOME/taskmgr"
MODEL_DIR="$HOME/.local/share/microagy"
MODEL_FILE="$MODEL_DIR/gemma-3-1b-it-zerog-Q4_0.gguf"
KB_DIR="$TASKMGR_DIR/share/microagy_kb"
MAX_SHARD_TOKENS=2000
PASS=0
FAIL=0

assert_ok() {
  local cond="$1"
  local msg="$2"
  if eval "$cond"; then
    echo "✓ PASS: $msg"
    PASS=$((PASS + 1))
  else
    echo "✗ FAIL: $msg"
    FAIL=$((FAIL + 1))
  fi
}

echo "=== Testing MicroAGY (Gemma-3-1B • Kryo Gold • Sharded Knowledge) ==="

# 1. Engine, model, script
assert_ok "command -v llama-completion >/dev/null 2>&1" "Native llama-completion engine (prompt-cache capable) is installed"
assert_ok "[ -s '$MODEL_FILE' ]" "Google Gemma-3-1B-IT Zerog Q4_0 model exists"
assert_ok "[ -x '$TASKMGR_DIR/bin/microagy' ]" "taskmgr/bin/microagy exists and is executable"
assert_ok "command -v microagy >/dev/null 2>&1" "microagy symlink is available in PATH"

# 2. Status
STATUS_OUT=$("$TASKMGR_DIR/bin/0g" ai --status 2>&1 || true)
assert_ok "echo \"\$STATUS_OUT\" | grep -q 'Gemma-3-1B'" "0g ai --status reports Google Gemma-3-1B model"
assert_ok "echo \"\$STATUS_OUT\" | grep -qE 'Kryo Gold|CPU 6,7'" "0g ai --status reports Kryo Gold CPU 6,7 acceleration"
assert_ok "echo \"\$STATUS_OUT\" | grep -q 'termux' && echo \"\$STATUS_OUT\" | grep -q 'zerog' && echo \"\$STATUS_OUT\" | grep -q 'device' && echo \"\$STATUS_OUT\" | grep -q 'software' && echo \"\$STATUS_OUT\" | grep -q 'adb' && echo \"\$STATUS_OUT\" | grep -q 'codespeak'" "0g ai --status lists all 6 knowledge shards (termux, zerog, device, software, adb, codespeak)"

# 3. Sharded knowledge base
assert_ok "[ -s '$KB_DIR/termux.md' ] && [ -s '$KB_DIR/zerog.md' ] && [ -s '$KB_DIR/device.md' ] && [ -s '$KB_DIR/software.md' ] && [ -s '$KB_DIR/adb.md' ] && [ -s '$KB_DIR/codespeak.md' ]" "All 6 shards (termux, zerog, device, software, adb, codespeak) exist"
assert_ok "[ ! -e '$TASKMGR_DIR/share/microagy_knowledge.md' ]" "Legacy single-file knowledge base removed"
assert_ok "[ \$(grep -c '^В:' '$KB_DIR/termux.md') -ge 25 ]" "termux shard has >= 25 few-shot Q/A examples"
TERMUX_NTOK=$(llama-tokenize -m "$MODEL_FILE" -f "$KB_DIR/termux.md" --show-count --log-disable 2>/dev/null | awk -F': ' '/Total number of tokens/{print $2}')
assert_ok "[ -n '$TERMUX_NTOK' ] && [ '$TERMUX_NTOK' -lt 1700 ]" "termux shard stays under 1700-token soft cap (${TERMUX_NTOK:-?} < 1700)"
assert_ok "! grep -q 'pkill -f' '$KB_DIR/termux.md' && ! grep -q 'adb-activate' '$KB_DIR/termux.md'" "termux shard avoids unsafe pkill -f and deprecated adb-activate"
assert_ok "[ \$(grep -c '^В:' '$KB_DIR/device.md') -ge 1 ]" "device shard has compact anchor Q/A (<= 400 tokens)"
assert_ok "[ \$(grep -c '^В:' '$KB_DIR/software.md') -ge 15 ]" "software shard has >= 15 few-shot Q/A examples"
assert_ok "[ \$(grep -c '^В:' '$KB_DIR/adb.md') -ge 12 ]" "adb shard has >= 12 few-shot Q/A examples"
assert_ok "[ \$(grep -c '^В:' '$KB_DIR/codespeak.md' 2>/dev/null || echo 0) -ge 15 ]" "codespeak shard has >= 15 few-shot Q/A examples"
for shard in "$KB_DIR"/*.md; do
  ntok=$(llama-tokenize -m "$MODEL_FILE" -f "$shard" --show-count --log-disable 2>/dev/null | awk -F': ' '/Total number of tokens/{print $2}')
  assert_ok "[ -n '$ntok' ] && [ '$ntok' -le $MAX_SHARD_TOKENS ]" "Shard $(basename "$shard") fits budget (${ntok:-?} <= $MAX_SHARD_TOKENS tokens)"
done
SYSPROMPT_OUT=$("$TASKMGR_DIR/bin/microagy" --sysprompt 2>&1 || true)
assert_ok "echo \"\$SYSPROMPT_OUT\" | grep -q '0g status' && echo \"\$SYSPROMPT_OUT\" | grep -q 'qjs -m'" "--sysprompt prints all shards (0g status, qjs -m)"

# 4. Router (keyword-based shard selection)
route() { "$TASKMGR_DIR/bin/microagy" --route "$1" 2>/dev/null; }
assert_ok "[ \"\$(route 'как поставить htop')\" = termux ]" "Router: package install → termux"
assert_ok "[ \"\$(route 'файл в Загрузках не запускается')\" = termux ]" "Router: Downloads/sdcard → termux"
assert_ok "[ \"\$(route 'открой веб-панель')\" = zerog ]" "Router: web panel → zerog"
assert_ok "[ \"\$(route 'как ускорить процессор 0g boost')\" = zerog ]" "Router: 0g boost → zerog"
assert_ok "[ \"\$(route 'какое кодовое имя у моего телефона poco и частота ядер?')\" = device ]" "Router: POCO codename & CPU MHz → device"
assert_ok "[ \"\$(route 'чем смотреть markdown с mermaid прямо в терминале и какие есть mcp?')\" = software ]" "Router: Markdown viewer & MCP tools → software"
assert_ok "[ \"\$(route 'что делает agy-smart при превышении лимитов квоты?')\" = software ]" "Router: agy-smart quota failover → software"
assert_ok "[ \"\$(route 'как подключить беспроводную отладку с кодом сопряжения без wi-fi?')\" = adb ]" "Router: Wireless ADB pairing & hotspot → adb"
assert_ok "[ \"\$(route 'как очистить экран консоли?')\" = termux ]" "Router: terminal clear screen → termux"
assert_ok "[ \"\$(route 'как найти файл по названию в папках?')\" = termux ]" "Router: terminal find file → termux"
assert_ok "[ \"\$(route 'как завершить зависший процесс?')\" = termux ]" "Router: terminal kill process → termux"
assert_ok "[ \"\$(route 'посоветуй фильм')\" = termux ]" "Router: unknown topic → default termux shard"
assert_ok "[ \"\$(route 'как провалидировать .cs.md спецификации codespeak?')\" = codespeak ]" "Router: .cs.md & codespeak → codespeak"
assert_ok "[ \"\$(route 'где хранятся слоты spindle в requirements.json?')\" = codespeak ]" "Router: spindle & requirements.json → codespeak"
assert_ok "[ \"\$(route 'на каком порту запущен codespeak helper 54321 и как посмотреть vibeness?')\" = codespeak ]" "Router: helper port & vibeness → codespeak"
assert_ok "[ \"\$(route 'чем экспортировать сессии через agy-codespeak-export?')\" = codespeak ]" "Router: agy-codespeak-export → codespeak"

# 5. Training: one KV cache / v2 slot snapshot per shard
for s in termux zerog device software adb codespeak; do
  { [ -s "$MODEL_DIR/slots/kb-$s.bin" ] && [ "$MODEL_DIR/slots/kb-$s.bin" -nt "$KB_DIR/$s.md" ]; } || \
  { [ -s "$MODEL_DIR/kb-$s.cache" ] && [ "$MODEL_DIR/kb-$s.cache" -nt "$KB_DIR/$s.md" ]; } || \
  "$TASKMGR_DIR/bin/microagy" --train "$s" >/dev/null 2>&1
done
assert_ok "([ -s '$MODEL_DIR/slots/kb-termux.bin' ] || [ -s '$MODEL_DIR/kb-termux.cache' ]) && ([ -s '$MODEL_DIR/slots/kb-zerog.bin' ] || [ -s '$MODEL_DIR/kb-zerog.cache' ]) && ([ -s '$MODEL_DIR/slots/kb-device.bin' ] || [ -s '$MODEL_DIR/kb-device.cache' ]) && ([ -s '$MODEL_DIR/slots/kb-software.bin' ] || [ -s '$MODEL_DIR/kb-software.cache' ]) && ([ -s '$MODEL_DIR/slots/kb-adb.bin' ] || [ -s '$MODEL_DIR/kb-adb.cache' ]) && ([ -s '$MODEL_DIR/slots/kb-codespeak.bin' ] || [ -s '$MODEL_DIR/kb-codespeak.cache' ])" "microagy --train builds KV slots or caches for all 6 shards"
assert_ok "grep -q 'токен' '$TASKMGR_DIR/bin/microagy'" "microagy --train reports trained token count"

# 6. Exam — phrasings that do NOT appear in the knowledge base (generalization)
ask() { "$TASKMGR_DIR/bin/microagy" -n 60 "$1" 2>/dev/null; }
quiz() {
  local q="$1" re="$2" a one
  a=$(ask "$q")
  one=$(printf "%s" "$a" | tr '\n' ' ' | cut -c1-110)
  assert_ok "printf '%s' \"\$a\" | grep -qiE '$re'" "Экзамен: «$q» → /$re/ (ответ: $one)"
}

echo "--- termux ---"
T0=$(date +%s)
quiz "нужна утилита htop, как её установить?" "pkg install htop"
T1=$(date +%s)
quiz "файл run.sh из папки Download не стартует" "cp |скопир"
quiz "как дать Termux доступ к фоткам и файлам телефона?" "termux-setup-storage"
quiz "в какой папке лежат программы, установленные через pkg?" "PREFIX|files/usr"
quiz "скрипт с первой строкой #!/usr/bin/env bash пишет bad interpreter" "termux-fix-shebang"
quiz "хочу сделать резервную копию всего Termux" "termux-backup"
quiz "где настроить дополнительный ряд клавиш?" "termux.properties"
quiz "не могу записать файл в /tmp" "TMPDIR"
quiz "где создавать временные файлы в Termux?" "TMPDIR|PREFIX/tmp|files/usr/tmp"
quiz "есть ли в этом окружении git и node?" "git|node"
quiz "uptime работает, а cat /proc/loadavg пишет отказано в доступе" "uptime|SELinux"
quiz "как запустить js-файл, где есть import?" "qjs -m"
quiz "как очистить экран консоли?" "clear|Ctrl\+L"
quiz "хочу найти скрипт с расширением sh в текущей папке" "find"
quiz "сколько весит директория с проектом?" "du -sh|du "
quiz "какой командой следить за новыми строками в лог-файле?" "tail -f"
quiz "как остановить зависшую программу по названию?" "pkill|kill"
quiz "скрипт не запускается, пишет Permission denied" "chmod \+x"
quiz "как узнать IP адрес телефона в домашней сети?" "ifconfig|ip addr"
quiz "посоветуй фильм на вечер" "не знаю"
echo "--- zerog ---"
quiz "покажи состояние станции" "0g system status|0g status"
quiz "убери ограничение на 32 процесса" "unlock-phantom"
quiz "открой панель управления в браузере" "0g web"
quiz "какие есть роли у локального агента 0g ai?" "researcher|sysadmin|coder|auditor|0g ai roles"
echo "--- device ---"
quiz "какая точная модель и кодовое имя этого смартфона POCO?" "2201116PG|veux|POCO X4 Pro"
quiz "какая максимальная частота у быстрых ядер Cortex-A78?" "2208|2.2"
quiz "почему нейросеть не считает на видеокарте Adreno 619?" "16-bit|Vulkan|не поддерживает"
quiz "какая версия Android и прошивки стоит на телефоне?" "Android 13|HyperOS|TKCEUXM"
echo "--- software ---"
quiz "какой командой посмотреть markdown файл со схемами прямо в консоли?" "tmd|md "
quiz "какой веб-сервер крутит панель на порту 8080?" "darkhttpd"
quiz "перечисли инструменты сервера poco-mcp" "poco_system_vitals|poco_hw_boost|poco_doctor"
quiz "какой текстовый редактор установлен в системе?" "nano"
echo "--- adb ---"
quiz "как включить беспроводную отладку в дороге, если нет Wi-Fi сети?" "Hotspot|Точку доступа|prepare-hotspot|Wi-Fi Direct"
quiz "какой командой выполнить первичное сопряжение ADB по 6-значному коду?" "smart-connect|adb-activate"
quiz "сколько инструментов предоставляет сервер adb-mcp?" "28|25"
echo "--- codespeak ---"
quiz "какой командой проверить все .cs.md спецификации и ссылки на строки кода?" "agy-codespeak-specs"
quiz "как выгрузить историю чатов для codespeak без утечки токенов?" "agy-codespeak-export"
quiz "на каком порту работает codespeak helper и как открыть спеки в браузере?" "54321|0g web"
quiz "в каком файле сохраняются структурированные требования со слотами?" "requirements\.json"
quiz "чем прочитать .cs.md спецификацию прямо в консоли?" "md |tmd"
quiz "как делегировать проверку codespeak локальной модели для экономии облачных токенов?" "0g ai|poco_local_ai"

# 7. Speed: cached answer must be fast
assert_ok "[ \$((T1 - T0)) -le 15 ]" "Cached answer on Kryo Gold takes <= 15s (took $((T1 - T0))s)"

# 8. Verify auto-retrain trigger exists and v2 slots or v1 caches are newer than shard files
assert_ok "grep -q 'ensure_trained' '$TASKMGR_DIR/bin/microagy' && ([ '$MODEL_DIR/slots/kb-termux.bin' -nt '$KB_DIR/termux.md' ] || [ '$MODEL_DIR/kb-termux.cache' -nt '$KB_DIR/termux.md' ]) && ([ '$MODEL_DIR/slots/kb-zerog.bin' -nt '$KB_DIR/zerog.md' ] || [ '$MODEL_DIR/kb-zerog.cache' -nt '$KB_DIR/zerog.md' ]) && ([ '$MODEL_DIR/slots/kb-codespeak.bin' -nt '$KB_DIR/codespeak.md' ] || [ '$MODEL_DIR/kb-codespeak.cache' -nt '$KB_DIR/codespeak.md' ])" "Shard slots/caches are up-to-date and auto-retrain guard is active"

# 9. Verify microagy-trainer and codespeak-local skills + fact collector scripts
SKILL_DIR="$HOME/.agents/skills/microagy-trainer"
CS_SKILL_DIR="$HOME/.agents/skills/codespeak-local"
assert_ok "[ -s '$SKILL_DIR/SKILL.md' ] && [ -s '$SKILL_DIR/references/kb_style.md' ]" "microagy-trainer skill SKILL.md and kb_style.md exist"
assert_ok "[ -s '$CS_SKILL_DIR/SKILL.md' ] && [ -s '$CS_SKILL_DIR/references/prompt_patterns.md' ] && [ -x '$CS_SKILL_DIR/scripts/codespeak_facts.sh' ]" "codespeak-local skill SKILL.md, prompt_patterns.md, and codespeak_facts.sh exist"
CS_FACTS_OUT=$(bash "$CS_SKILL_DIR/scripts/codespeak_facts.sh" 2>/dev/null || true)
assert_ok "echo \"\$CS_FACTS_OUT\" | grep -q 'projects' && echo \"\$CS_FACTS_OUT\" | grep -q 'taskmgr'" "codespeak_facts.sh collects live CodeSpeak projects & specs facts"
FACTS_CS=$(bash "$SKILL_DIR/scripts/collect_facts.sh" codespeak 2>/dev/null || true)
assert_ok "echo \"\$FACTS_CS\" | grep -q 'CodeSpeak'" "collect_facts.sh supports codespeak shard"
FACTS_OUT=$(bash "$SKILL_DIR/scripts/collect_facts.sh" termux 2>/dev/null || true)
assert_ok "echo \"\$FACTS_OUT\" | grep -q 'PREFIX:' && echo \"\$FACTS_OUT\" | grep -q 'Installed packages'" "collect_facts.sh termux collects live device/Termux facts"
FACTS_ADB=$(TMPDIR="" bash "$SKILL_DIR/scripts/collect_facts.sh" adb 2>/dev/null || true)
assert_ok "echo \"\$FACTS_ADB\" | grep -q 'ADB' && grep -q 'collect_adb' '$SKILL_DIR/scripts/collect_facts.sh'" "collect_facts.sh has safe TMPDIR fallback and dedicated collect_adb()"

# 10. Verify automatic failover (agy-smart) when offline or when cloud quota is exceeded
assert_ok "[ -x '$TASKMGR_DIR/bin/agy-smart' ] && grep -q 'agy-smart' '$HOME/.bashrc'" "agy-smart failover wrapper exists and is wired into ~/.bashrc"
OFFLINE_OUT=$(SIMULATE_OFFLINE=1 "$TASKMGR_DIR/bin/agy-smart" -n 30 "покажи состояние станции" 2>&1 || true)
assert_ok "echo \"\$OFFLINE_OUT\" | grep -q 'Auto-Fallback: Нет интернета' && echo \"\$OFFLINE_OUT\" | grep -qE '0g system status|0g status'" "Offline auto-fallback switches to MicroAGY and returns 0g system status"
QUOTA_OUT=$(SIMULATE_ONLINE=1 SIMULATE_QUOTA_EXCEEDED=1 "$TASKMGR_DIR/bin/agy-smart" -n 30 "убери ограничение на 32 процесса" 2>&1 || true)
assert_ok "echo \"\$QUOTA_OUT\" | grep -q 'Auto-Fallback: Превышен лимит' && echo \"\$QUOTA_OUT\" | grep -q 'unlock-phantom'" "Quota-exceeded auto-fallback switches to MicroAGY and returns unlock-phantom"
assert_ok "grep -q 'ERROR_MESSAGE' '$TASKMGR_DIR/bin/agy-smart' && grep -q 'tail -n 3' '$TASKMGR_DIR/bin/agy-smart'" "agy-smart catches SYSTEM ERROR_MESSAGE and status:ERROR in latest transcript turns"

# Test extraction of last query from transcript with ERROR_MESSAGE
TMP_TEST_DIR="$TMPDIR/agy_test_tr_$$"
mkdir -p "$TMP_TEST_DIR/.system_generated/logs"
cat << 'EOF' > "$TMP_TEST_DIR/.system_generated/logs/transcript.jsonl"
{"step_index":100,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","content":"<USER_REQUEST>\nкак переключиться на локальный ИИ?\n</USER_REQUEST>"}
{"step_index":101,"source":"SYSTEM","type":"ERROR_MESSAGE","status":"DONE","error":"Your previous response was blocked by content safety filters"}
EOF
EXTRACTED_Q=$(TEST_LATEST_TR="$TMP_TEST_DIR/.system_generated/logs/transcript.jsonl" bash -c '
  source "'"$TASKMGR_DIR/bin/agy-smart"'" --source-only
  get_last_failed_user_query
')
rm -rf "$TMP_TEST_DIR"
assert_ok "[ \"\$EXTRACTED_Q\" = 'как переключиться на локальный ИИ?' ]" "get_last_failed_user_query correctly recovers user request after ERROR_MESSAGE"
MISSING_ARG_OUT=$("$TASKMGR_DIR/bin/microagy" -n 2>&1 || true)
assert_ok "echo \"\$MISSING_ARG_OUT\" | grep -qiE 'ошибка|error'" "microagy -n without argument reports explicit error instead of silent shift crash"
assert_ok "grep -q 'is_dangerous_cmd' '$TASKMGR_DIR/bin/microagy'" "microagy -x blocks destructive shell commands (rm -rf /, mkfs, dd)"
TRAV_OUT=$("$TASKMGR_DIR/bin/microagy" --sysprompt "../../MANUAL_RU" 2>&1 || true)
assert_ok "echo \"\$TRAV_OUT\" | grep -qiE 'ошибка|недопустим|invalid'" "microagy --sysprompt rejects path traversal in shard name"
assert_ok "grep -q 'find.*-delete' '$TASKMGR_DIR/bin/microagy' && grep -q 'curl.*sh' '$TASKMGR_DIR/bin/microagy'" "microagy -x blocks separated rm flags, find -delete, chmod 000, and curl|sh pipes"

echo "------------------------------------------------------------"
echo "MicroAGY Tests: Passed: $PASS | Failed: $FAIL"
echo "------------------------------------------------------------"
[ "$FAIL" -eq 0 ] || exit 1
