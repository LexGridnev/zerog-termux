#!/data/data/com.termux/files/usr/bin/bash
#
# Модуль мониторинга системных ресурсов и лимита процессов Android (sysinfo).
# Соответствует Google Shell Style Guide.

#######################################
# Вычисляет использование оперативной памяти из /proc/meminfo.
# Globals:
#   SYS_MEM_TOTAL_MB
#   SYS_MEM_AVAIL_MB
#   SYS_MEM_USED_MB
#   SYS_MEM_USED_PCT
# Arguments:
#   None
# Outputs:
#   None
#######################################
get_memory_stats() {
  local mem_total_kb=0
  local mem_avail_kb=0
  local mem_free_kb=0
  local buffers_kb=0
  local cached_kb=0
  local key val _rest

  if [[ -r /proc/meminfo ]]; then
    while read -r key val _rest; do
      case "$key" in
        MemTotal:*) mem_total_kb="$val" ;;
        MemAvailable:*) mem_avail_kb="$val" ;;
        MemFree:*) mem_free_kb="$val" ;;
        Buffers:*) buffers_kb="$val" ;;
        Cached:*) cached_kb="$val" ;;
      esac
    done < /proc/meminfo
  fi

  if (( mem_avail_kb <= 0 )); then
    mem_avail_kb=$((mem_free_kb + buffers_kb + cached_kb))
  fi

  SYS_MEM_TOTAL_MB=$((mem_total_kb / 1024))
  SYS_MEM_AVAIL_MB=$((mem_avail_kb / 1024))
  if (( SYS_MEM_TOTAL_MB > 0 )); then
    SYS_MEM_USED_MB=$((SYS_MEM_TOTAL_MB - SYS_MEM_AVAIL_MB))
    SYS_MEM_USED_PCT=$((SYS_MEM_USED_MB * 100 / SYS_MEM_TOTAL_MB))
  else
    SYS_MEM_USED_MB=0
    SYS_MEM_USED_PCT=0
  fi
}

#######################################
# Вычисляет статистику дискового пространства для указанного пути.
# Globals:
#   HOME
#   SYS_DISK_TOTAL
#   SYS_DISK_USED
#   SYS_DISK_AVAIL
#   SYS_DISK_USED_PCT
# Arguments:
#   $1 - Целевой путь (по умолчанию: $HOME)
#######################################
get_storage_stats() {
  local target_path="${1:-$HOME}"
  local df_line _fs total used avail pct _mount
  df_line="$(df -h "$target_path" 2>/dev/null | tail -n 1)"

  read -r _fs total used avail pct _mount <<< "$df_line"
  SYS_DISK_TOTAL="$total"
  SYS_DISK_USED="$used"
  SYS_DISK_AVAIL="$avail"
  SYS_DISK_USED_PCT="${pct%%%}"
  if [[ -z "$SYS_DISK_USED_PCT" ]]; then
    SYS_DISK_USED_PCT=0
  fi
  return 0
}

#######################################
# Подсчитывает количество процессов пользователя и статус Phantom Process Killer.
# Globals:
#   SYS_PHANTOM_COUNT
#   SYS_PHANTOM_LIMIT
#   SYS_PHANTOM_REMAINING
#   SYS_PHANTOM_PCT
#   SYS_PHANTOM_STATUS
#######################################
get_phantom_process_stats() {
  local count
  count="$(ps -u "$(id -u)" -o pid= 2>/dev/null | wc -l)"
  SYS_PHANTOM_COUNT=$((count))
  SYS_PHANTOM_LIMIT=32
  SYS_PHANTOM_REMAINING=$((SYS_PHANTOM_LIMIT - SYS_PHANTOM_COUNT))
  if (( SYS_PHANTOM_REMAINING < 0 )); then
    SYS_PHANTOM_REMAINING=0
  fi
  SYS_PHANTOM_PCT=$((SYS_PHANTOM_COUNT * 100 / SYS_PHANTOM_LIMIT))

  if (( SYS_PHANTOM_COUNT >= 28 )); then
    SYS_PHANTOM_STATUS="danger"
  elif (( SYS_PHANTOM_COUNT >= 20 )); then
    SYS_PHANTOM_STATUS="warn"
  else
    SYS_PHANTOM_STATUS="ok"
  fi
}

#######################################
# Выводит системные метрики в формате JSON.
# Outputs:
#   JSON-объект на stdout
#######################################
get_system_json() {
  get_memory_stats
  get_storage_stats "$HOME"
  get_phantom_process_stats

  local uptime_str
  uptime_str="$(uptime 2>/dev/null | sed -e 's/^[ \t]*//' || echo "unknown")"

  cat << EOF
{
  "uptime": "$uptime_str",
  "memory": {
    "total_mb": $SYS_MEM_TOTAL_MB,
    "available_mb": $SYS_MEM_AVAIL_MB,
    "used_mb": $SYS_MEM_USED_MB,
    "used_pct": $SYS_MEM_USED_PCT
  },
  "storage": {
    "total": "$SYS_DISK_TOTAL",
    "used": "$SYS_DISK_USED",
    "avail": "$SYS_DISK_AVAIL",
    "used_pct": $SYS_DISK_USED_PCT
  },
  "phantom_processes": {
    "current": $SYS_PHANTOM_COUNT,
    "limit": $SYS_PHANTOM_LIMIT,
    "remaining": $SYS_PHANTOM_REMAINING,
    "pct": $SYS_PHANTOM_PCT,
    "status": "$SYS_PHANTOM_STATUS"
  }
}
EOF
}

#######################################
# Выводит форматированную сводку состояния ресурсов устройства.
# Outputs:
#   Текстовая сводка на stdout
#######################################
print_system_summary() {
  get_memory_stats
  get_storage_stats "$HOME"
  get_phantom_process_stats

  local color_rst="\033[0m"
  local color_bold="\033[1m"
  local color_green="\033[32m"
  local color_yellow="\033[33m"
  local color_red="\033[31m"
  local color_blue="\033[34m"

  local ph_color="$color_green"
  [[ "$SYS_PHANTOM_STATUS" == "warn" ]] && ph_color="$color_yellow"
  [[ "$SYS_PHANTOM_STATUS" == "danger" ]] && ph_color="$color_red"

  printf "%b%b=== [ZeroG System Vitals — Ресурсы устройства] ===%b\n" \
    "$color_bold" "$color_blue" "$color_rst"
  printf "• %bUptime:%b %s\n" \
    "$color_bold" "$color_rst" "$(uptime 2>/dev/null | sed 's/^[ \t]*//')"
  printf "• %bRAM:%b    %d MB / %d MB (%d%% used, %d MB free)\n" \
    "$color_bold" "$color_rst" \
    "$SYS_MEM_USED_MB" "$SYS_MEM_TOTAL_MB" "$SYS_MEM_USED_PCT" "$SYS_MEM_AVAIL_MB"
  printf "• %bDisk:%b   %s used / %s total (%s%% used, %s free)\n" \
    "$color_bold" "$color_rst" \
    "$SYS_DISK_USED" "$SYS_DISK_TOTAL" "$SYS_DISK_USED_PCT" "$SYS_DISK_AVAIL"
  printf "• %bPhantom Process Killer:%b %b%d / %d processes%b (%d remaining slots, status: %s)\n" \
    "$color_bold" "$color_rst" "$ph_color" \
    "$SYS_PHANTOM_COUNT" "$SYS_PHANTOM_LIMIT" "$color_rst" \
    "$SYS_PHANTOM_REMAINING" "$SYS_PHANTOM_STATUS"
  if [[ "$SYS_PHANTOM_STATUS" != "ok" ]]; then
    printf "  %bWARNING: Приближение к лимиту 32 дочерних процессов Android!%b\n" \
      "$color_red" "$color_rst"
  fi
}
