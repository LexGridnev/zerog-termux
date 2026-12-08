#!/data/data/com.termux/files/usr/bin/bash
#
# Модуль управления процессами, фильтрации, инспекции и безопасного завершения (procinfo).
# Соответствует Google Shell Style Guide.

#######################################
# Выводит сообщение об ошибке в stderr.
# Arguments:
#   $* - Текст ошибки
# Outputs:
#   Записывает строку в stderr
#######################################
procinfo::err() {
  echo "ERROR: $*" >&2
}

#######################################
# Выводит список всех процессов текущего пользователя Termux.
# Outputs:
#   Таблица процессов на stdout
#######################################
list_processes() {
  ps -u "$(id -u)" -o pid,ppid,user,%cpu,%mem,rss,stat,time,comm
}

#######################################
# Фильтрует список процессов по текстовому шаблону.
# Arguments:
#   $1 - Поисковый запрос (регулярное выражение)
# Outputs:
#   Отфильтрованная таблица процессов на stdout
#######################################
filter_processes() {
  local query="${1:-}"
  if [[ -n "$query" ]]; then
    local raw
    raw="$(list_processes)"
    printf '%s\n' "$raw" | head -n 1
    printf '%s\n' "$raw" | tail -n +2 | grep -iE -e "$query" || true
  else
    list_processes
  fi
}

#######################################
# Сортирует список процессов по выбранному ключу (cpu, mem, pid).
# Arguments:
#   $1 - Ключ сортировки (по умолчанию: cpu)
# Outputs:
#   Отсортированная таблица процессов на stdout
#######################################
sort_processes() {
  local sort_key="${1:-cpu}"
  local sort_flag=""
  case "$sort_key" in
    mem) sort_flag="--sort=-%mem" ;;
    cpu) sort_flag="--sort=-%cpu" ;;
    pid) sort_flag="--sort=pid" ;;
  esac
  if [[ -n "$sort_flag" ]]; then
    ps -u "$(id -u)" -o pid,ppid,user,%cpu,%mem,rss,stat,time,comm "$sort_flag"
  else
    list_processes
  fi
}

#######################################
# Выводит детальную информацию о процессе по его PID.
# Arguments:
#   $1 - Идентификатор процесса (PID)
# Outputs:
#   Карточка процесса на stdout или ERROR в stderr
# Returns:
#   0 при успехе, 1 если процесс не найден
#######################################
get_process_info() {
  local pid="${1:-}"
  if [[ -z "$pid" ]] || [[ ! -d "/proc/$pid" ]]; then
    procinfo::err "Process PID $pid does not exist."
    return 1
  fi

  local name=""
  local state=""
  local ppid=""
  local threads=""
  local vmrss=""
  local vmsize=""
  local fd_count=0

  if [[ -r "/proc/$pid/status" ]]; then
    name="$(grep '^Name:' "/proc/$pid/status" | awk '{print $2}')"
    state="$(grep '^State:' "/proc/$pid/status" | cut -f2-)"
    ppid="$(grep '^PPid:' "/proc/$pid/status" | awk '{print $2}')"
    threads="$(grep '^Threads:' "/proc/$pid/status" | awk '{print $2}')"
    vmrss="$(grep '^VmRSS:' "/proc/$pid/status" | awk '{$1=""; print $0}' | sed 's/^[ \t]*//')"
    vmsize="$(grep '^VmSize:' "/proc/$pid/status" | awk '{$1=""; print $0}' | sed 's/^[ \t]*//')"
  fi

  if [[ -d "/proc/$pid/fd" ]]; then
    fd_count="$(ls -1 "/proc/$pid/fd" 2>/dev/null | wc -l)"
  fi

  local cmdline=""
  if [[ -r "/proc/$pid/cmdline" ]]; then
    cmdline="$(tr '\0' ' ' < "/proc/$pid/cmdline")"
  fi
  [[ -z "$cmdline" ]] && cmdline="$name"

  cat << EOF
PID: $pid
Name: $name
State: $state
PPID: $ppid
Threads: $threads
VmRSS: ${vmrss:-0 kB}
VmSize: ${vmsize:-0 kB}
Open FDs: $fd_count
Command: $cmdline
EOF
}

#######################################
# Проверяет, защищён ли процесс от завершения (PID 1, текущая оболочка, agy, termux).
# Arguments:
#   $1 - PID процесса
# Returns:
#   0 если процесс защищён, 1 если можно завершать
#######################################
is_protected_pid() {
  local pid="${1:-}"
  [[ -z "$pid" ]] && return 1
  if ! printf '%s' "$pid" | grep -qE '^[0-9]+$'; then
    return 0
  fi

  if (( pid <= 1 )); then
    return 0
  fi
  if (( pid == $$ )) || (( pid == PPID )); then
    return 0
  fi

  if [[ -d "/proc/$pid" ]]; then
    local comm=""
    comm="$(cat "/proc/$pid/comm" 2>/dev/null || true)"
    case "$comm" in
      agy|init|termux*|system_server)
        return 0
        ;;
    esac
  fi

  return 1
}

#######################################
# Безопасно отправляет сигнал процессу после проверки защиты.
# Arguments:
#   $1 - PID процесса
#   $2 - Сигнал (по умолчанию: TERM)
# Returns:
#   0 при успехе, 1 при ошибке или попытке завершить защищённый процесс
#######################################
safe_kill_process() {
  local pid="${1:-}"
  local sig="${2:-TERM}"

  if [[ -z "$pid" ]]; then
    procinfo::err "No PID provided."
    return 1
  fi

  if ! printf '%s' "$pid" | grep -qE '^[1-9][0-9]*$'; then
    procinfo::err "Invalid or protected PID '$pid'."
    return 1
  fi

  if ! printf '%s' "$sig" | grep -qE '^[A-Za-z0-9]+$'; then
    procinfo::err "Invalid signal '$sig'."
    return 1
  fi

  if is_protected_pid "$pid"; then
    procinfo::err "Process $pid is protected and cannot be terminated!"
    return 1
  fi

  if ! kill -0 "$pid" 2>/dev/null; then
    echo "WARNING: Process $pid is not running." >&2
    return 0
  fi

  kill -s "$sig" "$pid" 2>/dev/null || kill -"$sig" "$pid"
}

#######################################
# Экспортирует список процессов пользователя в формате JSON-массива.
# Outputs:
#   JSON-массив на stdout
#######################################
get_processes_json() {
  ps -u "$(id -u)" -o pid,ppid,user,%cpu,%mem,rss,stat,time,comm | tail -n +2 | awk '
  BEGIN {
    print "["
    first = 1
  }
  {
    pid = $1
    ppid = $2
    user = $3
    cpu = $4
    mem = $5
    rss = $6
    stat = $7
    time = $8
    comm = $9
    for (i = 10; i <= NF; i++) {
      comm = comm " " $i
    }
    gsub(/\\/, "\\\\", comm)
    gsub(/"/, "\\\"", comm)

    if (!first) {
      print ","
    }
    printf "  {\"pid\": %s, \"ppid\": %s, \"user\": \"%s\", \"cpu\": %s, \"mem\": %s, \"rss_kb\": %s, \"stat\": \"%s\", \"time\": \"%s\", \"comm\": \"%s\"}", pid, ppid, user, cpu, mem, rss, stat, time, comm
    first = 0
  }
  END {
    print "\n]"
  }
  '
}
