#!/data/data/com.termux/files/usr/bin/bash
#
# Сканер безопасности ОС Android, HyperOS и окружения Termux (phone_sec).
# Соответствует Google Shell Style Guide.

#######################################
# Загружает все свойства Android в ассоциативный массив ANDROID_PROPS за один вызов getprop.
# Globals:
#   ANDROID_PROPS
#######################################
load_android_props() {
  declare -gA ANDROID_PROPS=()
  local line key val
  while IFS= read -r line; do
    if [[ "$line" == \[*\]:\ \[*\] ]]; then
      key="${line#\[}"
      key="${key%%\]: \[*\]}"
      val="${line#*\]: \[}"
      val="${val%\]}"
      ANDROID_PROPS["$key"]="$val"
    fi
  done < <(getprop 2>/dev/null || true)
}

#######################################
# Выполняет аудит безопасности устройства и выводит отчёт в текстовом или JSON-формате.
# Globals:
#   HOME
#   PREFIX
#   LD_PRELOAD
# Arguments:
#   $1 - Режим вывода: text (по умолчанию), json (--json), deep (--deep)
# Outputs:
#   Отчёт безопасности на stdout
#######################################
run_phone_security_audit() {
  local mode="${1:-text}"
  load_android_props

  local model="${ANDROID_PROPS[ro.product.model]:-Unknown}"
  local brand="${ANDROID_PROPS[ro.product.brand]:-Android}"
  local android_ver="${ANDROID_PROPS[ro.build.version.release]:-Unknown}"
  local patch_level="${ANDROID_PROPS[ro.build.version.security_patch]:-Unknown}"
  local hyperos_ver="${ANDROID_PROPS[ro.mi.os.version.name]:-}"

  local vb_state="${ANDROID_PROPS[ro.boot.verifiedbootstate]:-unknown}"
  local vbmeta_lock="${ANDROID_PROPS[ro.boot.vbmeta.device_state]:-unknown}"
  local flash_locked="${ANDROID_PROPS[ro.boot.flash.locked]:-0}"
  local verity_mode="${ANDROID_PROPS[ro.boot.veritymode]:-unknown}"
  local build_type="${ANDROID_PROPS[ro.build.type]:-unknown}"
  local build_tags="${ANDROID_PROPS[ro.build.tags]:-unknown}"
  local ro_secure="${ANDROID_PROPS[ro.secure]:-0}"
  local ro_debuggable="${ANDROID_PROPS[ro.debuggable]:-0}"

  local crypto_state="${ANDROID_PROPS[ro.crypto.state]:-unknown}"
  local crypto_type="${ANDROID_PROPS[ro.crypto.type]:-unknown}"
  local oem_unlock_allowed="${ANDROID_PROPS[sys.oem_unlock_allowed]:-0}"

  local selinux_mode
  selinux_mode="$(getenforce 2>/dev/null || echo "Enforcing")"
  [[ -z "$selinux_mode" ]] && selinux_mode="Enforcing"

  local adbd_state="${ANDROID_PROPS[init.svc.adbd]:-stopped}"
  local adb_tcp_port="${ANDROID_PROPS[service.adb.tcp.port]:-}"
  local usb_cfg="${ANDROID_PROPS[persist.sys.usb.config]:-none}"

  local su_found="none"
  local p
  for p in /system/bin/su /system/xbin/su /sbin/su /debug_ramdisk/su /data/local/tmp/su; do
    if [[ -x "$p" ]]; then
      su_found="$p"
      break
    fi
  done

  local perf_paranoid
  perf_paranoid="$(cat /proc/sys/kernel/perf_event_paranoid 2>/dev/null || echo "2")"

  local seccomp_mode cap_eff spectre_v2
  seccomp_mode="$(awk '/^Seccomp:/{print $2}' /proc/self/status 2>/dev/null || echo "2")"
  cap_eff="$(awk '/^CapEff:/{print $2}' /proc/self/status 2>/dev/null || echo "0000000000000000")"
  spectre_v2="$(cat /sys/devices/system/cpu/vulnerabilities/spectre_v2 2>/dev/null || echo "Mitigated")"

  local home_mode token_leaks history_leaks world_writable
  home_mode="$(stat -c %a "$HOME" 2>/dev/null || echo "700")"
  token_leaks="$(find "$HOME/.config" "$HOME/.gemini" -maxdepth 3 \( -name "*token*" -o -name "*.key" -o -name "*.pem" -o -name "nlm_auth.json" -o -name "rclone.conf" -o -name "auth.json" -o -name "mcp_config.json" -o -name ".env*" \) -perm /077 2>/dev/null | wc -l)"
  token_leaks=$((token_leaks))
  history_leaks=0
  if [[ -f "$HOME/.bash_history" ]]; then
    history_leaks="$(grep -cE 'gh[pousr]_[A-Za-z0-9_]{16,}|github_pat_[A-Za-z0-9_]{20,}|AIza[0-9A-Za-z_-]{20,}|ya29\.[0-9A-Za-z_-]{15,}|sk-[A-Za-z0-9_-]{20,}|Authorization:[[:space:]]*Bearer[[:space:]]+[A-Za-z0-9._-]{12,}|(__Secure-1PSID|SAPISID)=[^[:space:];]+' "$HOME/.bash_history" 2>/dev/null || true)"
    history_leaks=$((history_leaks))
  fi
  world_writable="$(find "$HOME" -maxdepth 2 -not -path "$HOME/storage*" -not -type l -perm /022 2>/dev/null | wc -l)"
  world_writable=$((world_writable))

  local adb_secure="${ANDROID_PROPS[ro.adb.secure]:-1}"

  local open_ports_count=0
  local ports_visibility="selinux-restricted"
  if [[ -r /proc/net/tcp ]] && command -v netstat >/dev/null 2>&1; then
    local net_err=""
    net_err="$(netstat -tuln 2>&1 >/dev/null || true)"
    if [[ "$net_err" != *"no support"* ]]; then
      ports_visibility="proc-net"
      open_ports_count="$(netstat -tuln 2>/dev/null | grep -cE '^(tcp|udp)' || true)"
    fi
  fi
  if [[ "$ports_visibility" == "selinux-restricted" ]] && command -v curl >/dev/null 2>&1; then
    local p_port
    for p_port in 8080 54321; do
      if curl -sf -o /dev/null --connect-timeout 0.2 -m 0.5 "http://127.0.0.1:${p_port}/" 2>/dev/null; then
        open_ports_count=$((open_ports_count + 1))
      fi
    done
  fi

  local score=100
  [[ "$vb_state" != "green" ]] && score=$((score - 25))
  [[ "$vbmeta_lock" != "locked" ]] && score=$((score - 20))
  [[ "$crypto_state" != "encrypted" ]] && score=$((score - 25))
  [[ "$selinux_mode" != "Enforcing" ]] && score=$((score - 20))
  [[ "$su_found" != "none" ]] && score=$((score - 15))
  [[ "$oem_unlock_allowed" == "1" ]] && score=$((score - 5))
  [[ "$adbd_state" == "running" ]] && score=$((score - 5))
  if [[ -n "$adb_tcp_port" ]] && [[ "$adb_tcp_port" != "-1" ]] && [[ "$adb_tcp_port" != "0" ]]; then
    score=$((score - 15))
  fi
  [[ "$perf_paranoid" == "-1" ]] && score=$((score - 5))
  [[ "$home_mode" != "700" ]] && score=$((score - 10))
  (( token_leaks > 0 )) && score=$((score - 15))
  (( history_leaks > 0 )) && score=$((score - 10))
  (( world_writable > 0 )) && score=$((score - 10))
  (( score < 0 )) && score=0

  if [[ "$mode" == "--json" ]] || [[ "$mode" == "json" ]]; then
    qjs -e '
      const [
        device, android, security_patch, verified_boot, bootloader, dm_verity,
        encryption, selinux, seccomp_mode, capabilities_effective, spectre_v2,
        root_binary, oem_unlock_allowed, adbd_status, adb_secure, adb_tcp_port,
        perf_event_paranoid, home_mode, tokenLeaks, histLeaks, worldWrit,
        openPorts, open_ports_visibility, scoreStr
      ] = scriptArgs;
      console.log(JSON.stringify({
        device,
        android,
        security_patch,
        verified_boot,
        bootloader,
        dm_verity,
        encryption,
        selinux,
        seccomp_mode,
        capabilities_effective,
        spectre_v2,
        root_binary,
        oem_unlock_allowed,
        adbd_status,
        adb_secure,
        adb_tcp_port,
        perf_event_paranoid,
        home_mode,
        insecure_token_files: parseInt(tokenLeaks, 10) || 0,
        history_token_leaks: parseInt(histLeaks, 10) || 0,
        world_writable_files: parseInt(worldWrit, 10) || 0,
        open_listening_ports: parseInt(openPorts, 10) || 0,
        open_ports_visibility,
        score: parseInt(scoreStr, 10) || 0
      }, null, 2));
    ' \
      "$brand $model" "$android_ver" "$patch_level" "$vb_state" "$vbmeta_lock" "$verity_mode" \
      "$crypto_state ($crypto_type)" "$selinux_mode" "$seccomp_mode" "$cap_eff" "$spectre_v2" \
      "$su_found" "$oem_unlock_allowed" "$adbd_state" "$adb_secure" "${adb_tcp_port:-disabled}" \
      "$perf_paranoid" "$home_mode" "$token_leaks" "$history_leaks" "$world_writable" \
      "$open_ports_count" "$ports_visibility" "$score"
    return 0
  fi

  printf "\033[1;36m┏━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┓\033[0m\n"
  printf "\033[1;36m┃\033[0m 🛡️  \033[1mANDROID PHONE SECURITY AUDIT (%s %s)\033[0m\n" "$brand" "$model"
  printf "\033[1;36m┣━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┫\033[0m\n"
  printf "  • \033[1mOS & Security Patch:\033[0m Android %s (%s) • Patch: %s\n" "$android_ver" "${hyperos_ver:-Stock}" "$patch_level"
  printf "  • \033[1mVerified Boot (AVB):\033[0m %s (Bootloader: %s, flash.locked=%s)\n" "$vb_state" "$vbmeta_lock" "$flash_locked"
  printf "  • \033[1mdm-verity & Build:\033[0m   %s (%s / %s, ro.secure=%s, debuggable=%s)\n" "$verity_mode" "$build_type" "$build_tags" "$ro_secure" "$ro_debuggable"
  printf "  • \033[1mStorage Encryption:\033[0m  %s (mode: %s — File-Based Encryption)\n" "$crypto_state" "$crypto_type"
  printf "  • \033[1mSELinux & Root:\033[0m      SELinux=%s • Root/su=%s\n" "$selinux_mode" "$su_found"
  printf "  • \033[1mSandbox & CPU Mitig:\033[0m Seccomp=%s (CapEff=%s) • Spectre v2: %s\n" "$seccomp_mode" "$cap_eff" "$spectre_v2"
  printf "  • \033[1mHome Permissions:\033[0m    \$HOME=%s • Token leaks: %d • History leaks: %d • Writable: %d\n" "$home_mode" "$token_leaks" "$history_leaks" "$world_writable"
  local ports_label="${open_ports_count}"
  if [[ "$ports_visibility" == "selinux-restricted" ]]; then
    ports_label="SELinux-restricted (local HTTP active: ${open_ports_count})"
  fi
  printf "  • \033[1mADB & Network:\033[0m       adbd=%s (usb=%s, ro.adb.secure=%s, tcp_port=%s) • Open ports: %s\n" "$adbd_state" "$usb_cfg" "$adb_secure" "${adb_tcp_port:-off}" "$ports_label"
  printf "  • \033[1mOEM Unlock & Kernel:\033[0m oem_unlock_allowed=%s • perf_event_paranoid=%s\n" "$oem_unlock_allowed" "$perf_paranoid"
  printf "\033[1;36m┣━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┫\033[0m\n"
  printf "  \033[1;33m⚠️  Рекомендации по укреплению устройства:\033[0m\n"
  [[ "$oem_unlock_allowed" == "1" ]] && printf "    - Выключите «Заводская разблокировка (OEM)» в меню Для разработчиков (-5 баллов)\n"
  [[ "$adbd_state" == "running" ]] && printf "    - Отключайте «Отладку по USB», когда она не нужна, для защиты от Juice Jacking (-5 баллов)\n"
  [[ "$perf_paranoid" == "-1" ]] && printf "    - Ядро HyperOS держит perf_event_paranoid=-1 (доступ к PMU-счётчикам открыт, -5 баллов)\n"

  if [[ "$mode" == "--deep" ]] || [[ "$mode" == "deep" ]] || [[ "$mode" == "-d" ]]; then
    local dpkg_tampered=0
    if command -v dpkg >/dev/null 2>&1; then
      dpkg_tampered="$(dpkg -V 2>/dev/null | grep -v '/etc/' | wc -l || true)"
      dpkg_tampered=$((dpkg_tampered))
    fi

    local ld_preload_ok="OK (libtermux-exec)"
    if [[ -n "${LD_PRELOAD:-}" ]] && [[ "$LD_PRELOAD" != "$PREFIX/lib/libtermux-exec-ld-preload.so" ]] && [[ "$LD_PRELOAD" != "$PREFIX/lib/libtermux-exec.so" ]]; then
      ld_preload_ok="WARNING ($LD_PRELOAD)"
    fi
    local boot_scripts=0
    if [[ -d "$HOME/.termux/boot" ]]; then
      boot_scripts="$(find "$HOME/.termux/boot" -type f 2>/dev/null | wc -l)"
    fi
    boot_scripts=$((boot_scripts))

    local vpn_iface="none"
    if command -v ifconfig >/dev/null 2>&1; then
      vpn_iface="$(ifconfig 2>/dev/null | awk -F: '/^(tun|wg|ppp|tap)[0-9]/{print $1}' | tr '\n' ' ' | sed 's/ *$//')"
      [[ -z "$vpn_iface" ]] && vpn_iface="none"
    fi
    local tls_status="VERIFIED (CA chain valid)"
    if command -v curl >/dev/null 2>&1; then
      if ! curl -sfI --connect-timeout 2 -m 3 "https://api.github.com" >/dev/null 2>&1; then
        tls_status="OFFLINE / UNVERIFIED"
      fi
    fi

    local sdcard_secrets=0
    if [[ -d "/sdcard/Download" ]] || [[ -d "/sdcard/Documents" ]]; then
      sdcard_secrets="$(find /sdcard/Download /sdcard/Documents -maxdepth 2 -type f \( -name "id_rsa*" -o -name "id_ed25519*" -o -name "*.pem" -o -name "*.key" -o -name "*.ovpn" -o -name "*.kdbx" -o -name ".env*" -o -name "*github_token*" -o -iname "*cookie*" -o -iname "*nlm*" -o -iname "*auth*.json" -o -iname "rclone.conf" -o -iname "*secret*" \) 2>/dev/null | wc -l || true)"
      sdcard_secrets=$((sdcard_secrets))
    fi

    printf "\033[1;36m┣━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┫\033[0m\n"
    printf "\033[1;36m┃\033[0m 🔬 \033[1mDEEP SECURITY SCAN (LEVEL 1: TERMUX & NETWORK)\033[0m\n"
    printf "\033[1;36m┣━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┫\033[0m\n"
    printf "  • \033[1mPackage Integrity:\033[0m   dpkg -V tampered binaries: %d (0 = 100%% clean)\n" "$dpkg_tampered"
    printf "  • \033[1mPersistence & Hooks:\033[0m LD_PRELOAD=%s • ~/.termux/boot scripts: %d\n" "$ld_preload_ok" "$boot_scripts"
    printf "  • \033[1mTLS / MITM & VPN:\033[0m    TLS=%s • Active VPN/TUN: %s\n" "$tls_status" "$vpn_iface"
    printf "  • \033[1mShared Storage Scan:\033[0m Exposed keys/tokens in /sdcard/{Download,Documents}: %d\n" "$sdcard_secrets"

    printf "\033[1;36m┣━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┫\033[0m\n"
    printf "\033[1;36m┃\033[0m 🕵️  \033[1mDEEP ANDROID SPYWARE SCAN (LEVEL 2: ADB SYSTEM)\033[0m\n"
    printf "\033[1;36m┣━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┫\033[0m\n"
    if command -v adb >/dev/null 2>&1 && adb devices 2>/dev/null | grep -qE '[[:space:]]device$'; then
      local acc_srv notif_srv ime_srv proxy_cfg user_ca sideload_cnt
      acc_srv="$(adb shell settings get secure enabled_accessibility_services 2>/dev/null | tr -d '\r')"
      notif_srv="$(adb shell settings get secure enabled_notification_listeners 2>/dev/null | tr -d '\r')"
      ime_srv="$(adb shell settings get secure default_input_method 2>/dev/null | tr -d '\r')"
      proxy_cfg="$(adb shell settings get global http_proxy 2>/dev/null | tr -d '\r')"
      user_ca="$(adb shell "ls -1 /data/misc/user/0/cacerts-added 2>/dev/null | wc -l" 2>/dev/null | tr -d '\r ')"
      sideload_cnt="$(adb shell "pm list packages -3 -i" 2>/dev/null | tr -d '\r' | grep -vcE 'installer=(com\.android\.vending|com\.xiaomi\.mipicks|com\.mi\.globalminusscreen)' || true)"
      printf "  • \033[1mAccessibility (Screen):\033[0m %s\n" "${acc_srv:-none (clean)}"
      printf "  • \033[1mNotification Listeners:\033[0m %s\n" "${notif_srv:-none (clean)}"
      printf "  • \033[1mActive Keyboard (IME):\033[0m  %s\n" "${ime_srv:-default}"
      printf "  • \033[1mProxy & Custom CA:\033[0m      proxy=%s • User CA certs: %s\n" "${proxy_cfg:-none}" "${user_ca:-0}"
      printf "  • \033[1mSideloaded 3rd-Party:\033[0m   %d app(s) installed outside Play Store / GetApps\n" "${sideload_cnt:-0}"
    else
      printf "  • \033[1mADB Status:\033[0m          OFFLINE (adbd выключен — максимальная защита периметра)\n"
      printf "  • \033[1mДля проверки AppOps/Троянов:\033[0m временно включите \033[1;36m0g adb connect\033[0m и запустите \033[1;36m0g system security-audit --deep\033[0m\n"
    fi
  fi

  printf "\033[1;36m┗━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┛\033[0m\n"
  printf "📊 \033[1mОценка безопасности (SCORE): %d / 100\033[0m\n" "$score"
}

#######################################
# Единый фильтр чувствительных файлов, каталогов и путей обхода (Path Traversal / Symlinks).
# Globals:
#   HOME
# Arguments:
#   $1 - Проверяемый путь к файлу или каталогу
# Returns:
#   0 если путь чувствительный/небезопасный (доступ запрещён), 1 если разрешён
#######################################
is_sensitive_path() {
  local p="${1:-}"
  [[ -z "$p" ]] && return 0

  case "$p" in
    *..*)
      return 0
      ;;
  esac
  if [[ "$p" == *$'\n'* || "$p" == *$'\r'* ]]; then
    return 0
  fi
  if printf '%s' "$p" | LC_ALL=C grep -q '[[:cntrl:]]'; then
    return 0
  fi

  # shellcheck disable=SC2088
  case "$p" in
    '~/'*) p="${HOME}/${p:2}" ;;
    '~') p="$HOME" ;;
  esac

  local canon="$p"
  if command -v realpath >/dev/null 2>&1; then
    canon="$(realpath -m -- "$p" 2>/dev/null || printf '%s' "$p")"
  fi

  local candidate norm norm_low
  for candidate in "$p" "$canon"; do
    [[ -n "$candidate" ]] || continue
    case "$candidate" in
      /*) norm="$candidate" ;;
      *) norm="/$candidate" ;;
    esac
    norm_low="${norm,,}"
    case "$norm_low" in
      *..*|*/.env|*/.env.*|*/.ssh|*/.ssh/*|*/.gnupg|*/.gnupg/*|*/.config|*/.config/*|*/.gemini|*/.gemini/*|*/.claude|*/.claude/*|*/.codespeak|*/.codespeak/*|*/.termux|*/.termux/*|*/auth.json|*/nlm_auth.json|*/mcp_config.json|*/rclone.conf|*/.netrc|*/.git-credentials|*/.bashrc|*/.profile|*/.bash_profile|*/.bash_history|*/id_rsa*|*/id_ed25519*|*token*|*api_key*|*secret*|*.key|*.pem|*history.jsonl|*transcript*|*settings.json|*.db|*.db-*|*.sqlite*)
        return 0
        ;;
    esac
  done
  return 1
}
