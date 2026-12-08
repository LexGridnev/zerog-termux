#!/data/data/com.termux/files/usr/bin/bash
#
# Экспортер полного состояния устройства, задач и процессов в JSON (api_exporter).
# Соответствует Google Shell Style Guide.

TASKMGR_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/data/data/com.termux/files/home/taskmgr/lib/sysinfo.sh
. "$TASKMGR_LIB_DIR/sysinfo.sh"
# shellcheck source=/data/data/com.termux/files/home/taskmgr/lib/procinfo.sh
. "$TASKMGR_LIB_DIR/procinfo.sh"
# shellcheck source=/data/data/com.termux/files/home/taskmgr/lib/supervisor.sh
. "$TASKMGR_LIB_DIR/supervisor.sh"
# shellcheck source=/data/data/com.termux/files/home/taskmgr/lib/llm_daemon.sh
[[ -r "$TASKMGR_LIB_DIR/llm_daemon.sh" ]] && . "$TASKMGR_LIB_DIR/llm_daemon.sh"
# shellcheck source=/data/data/com.termux/files/home/taskmgr/lib/llm_hybrid.sh
[[ -r "$TASKMGR_LIB_DIR/llm_hybrid.sh" ]] && . "$TASKMGR_LIB_DIR/llm_hybrid.sh"

#######################################
# Агрегирует метрики устройства, здоровье AGY, задачи и процессы в JSON.
# Globals:
#   HOME
#   PREFIX
# Arguments:
#   $1 - Целевой файл JSON (если пуст, выводит на stdout)
# Outputs:
#   JSON-документ в файл или на stdout
#######################################
export_taskmgr_json() {
  local target_file="${1:-}"
  local now
  now="$(date -Iseconds 2>/dev/null || date +"%Y-%m-%dT%H:%M:%S")"

  local sys_json
  sys_json="$(get_system_json)"

  local tasks_json
  tasks_json="$(supervisor_get_json)"

  local procs_json
  procs_json="$(get_processes_json)"

  local agy_json="{}"
  if [[ -x "$HOME/taskmgr/bin/agy-doctor" ]]; then
    agy_json="$("$HOME/taskmgr/bin/agy-doctor" json 2>/dev/null || echo "{}")"
  fi

  local ai_daemon_json='{"status":"STOPPED","preset":"none","slots":[]}'
  if declare -f llm_daemon_status >/dev/null 2>&1; then
    ai_daemon_json="$(llm_daemon_status --json 2>/dev/null || echo '{"status":"STOPPED","preset":"none","slots":[]}')"
  fi

  local ai_hybrid_json='{"local_decisions":0,"cloud_escalations":0,"offline_fallbacks":0,"last_source":"none","last_latency_ms":0}'
  if declare -f llm_hybrid_get_stats >/dev/null 2>&1; then
    ai_hybrid_json="$(llm_hybrid_get_stats 2>/dev/null || echo "$ai_hybrid_json")"
  fi

  local tmp_file
  tmp_file="${PREFIX:-/data/data/com.termux/files/usr}/tmp/taskmgr_tmp_$$.json"
  umask 077

  cat << EOF > "$tmp_file"
{
  "timestamp": "$now",
  "system": $sys_json,
  "agy_health": $agy_json,
  "ai_daemon": $ai_daemon_json,
  "ai_hybrid": $ai_hybrid_json,
  "supervised_tasks": $tasks_json,
  "processes": $procs_json
}
EOF

  if [[ -n "$target_file" ]]; then
    mkdir -p "$(dirname "$target_file")"
    mv -f "$tmp_file" "$target_file"
  else
    cat "$tmp_file"
    rm -f "$tmp_file"
  fi
}
