#!/data/data/com.termux/files/usr/bin/bash
#
# ZeroG Termux UI & Ergonomics Manager (theme, properties, font, readline, PS1, shortcuts).
# Follows Google Shell Style Guide; shellcheck -S warning clean.

readonly ZEROG_FONT_URL="https://github.com/ryanoasis/nerd-fonts/raw/v3.3.0/patched-fonts/JetBrainsMono/NoLigatures/Regular/JetBrainsMonoNLNerdFontMono-Regular.ttf"
readonly ZEROG_FONT_SHA256="6cfeffcad3f4f79f4b8899fc1dc628804bf88c40da70a684063d4e761b6dce78"
readonly ZEROG_UI_START_MARKER="# >>> ZEROG_UI_START >>>"
readonly ZEROG_UI_END_MARKER="# <<< ZEROG_UI_END <<<"

if ! declare -F err >/dev/null 2>&1; then
  err() {
    echo "ERROR: $*" >&2
  }
fi

#######################################
# Returns template directory path.
#######################################
termux_ui_tpl_dir() {
  local base_dir="${TASKMGR_DIR:-$HOME/taskmgr}"
  printf "%s/share/termux_ui\n" "$base_dir"
}

#######################################
# Validates requested color theme name strictly (allowlist).
# Arguments:
#   $1 - Theme name (github-dark or amoled)
#######################################
termux_ui_validate_theme() {
  local theme="${1:-}"
  case "$theme" in
    github-dark|amoled)
      return 0
      ;;
    *)
      err "Неподдерживаемая тема '$theme'. Допустимые значения: github-dark, amoled"
      return 2
      ;;
  esac
}

#######################################
# Reloads Termux app settings if termux-reload-settings is available.
#######################################
termux_ui_reload() {
  if command -v termux-reload-settings >/dev/null 2>&1; then
    termux-reload-settings >/dev/null 2>&1 || true
  fi
}

#######################################
# Creates a timestamped backup of existing Termux & shell configs.
#######################################
termux_ui_backup() {
  local backup_root="$HOME/.config/zerog/termux_backup"
  local stamp
  local backup_dir

  umask 077
  stamp="$(date +%Y%m%d_%H%M%S)_$$"
  backup_dir="$backup_root/$stamp"
  mkdir -p "$backup_root" "$backup_dir"
  chmod 700 "$backup_root" "$backup_dir"

  [[ -f "$HOME/.termux/termux.properties" ]] && cp -f "$HOME/.termux/termux.properties" "$backup_dir/termux.properties"
  [[ -f "$HOME/.termux/colors.properties" ]] && cp -f "$HOME/.termux/colors.properties" "$backup_dir/colors.properties"
  [[ -f "$HOME/.termux/font.ttf" ]] && cp -f "$HOME/.termux/font.ttf" "$backup_dir/font.ttf"
  [[ -f "$HOME/.inputrc" ]] && cp -f "$HOME/.inputrc" "$backup_dir/inputrc"
  [[ -f "$HOME/.bashrc" ]] && cp -f "$HOME/.bashrc" "$backup_dir/bashrc"
  [[ -f "$HOME/.hushlogin" ]] && cp -f "$HOME/.hushlogin" "$backup_dir/hushlogin"

  printf "%s\n" "$backup_dir" > "$backup_root/latest"
  chmod 600 "$backup_root/latest"
  printf "%s\n" "$backup_dir"
}

#######################################
# Verifies SHA-256 checksum of a font file; deletes file on mismatch.
# Arguments:
#   $1 - Path to font file
#   $2 - Expected SHA-256 hex digest (optional, defaults to ZEROG_FONT_SHA256)
#######################################
termux_ui_verify_font_sha256() {
  local file_path="${1:-}"
  local expected_sha="${2:-$ZEROG_FONT_SHA256}"
  local actual_sha

  if [[ ! -f "$file_path" ]]; then
    err "Файл шрифта не найден: $file_path"
    return 1
  fi

  actual_sha="$(sha256sum "$file_path" | awk '{print $1}')"
  if [[ "$actual_sha" != "$expected_sha" ]]; then
    err "Ошибка SHA-256 шрифта (ожидалось $expected_sha, получено $actual_sha). Удаление ненадёжного файла."
    rm -f "$file_path"
    return 1
  fi
  return 0
}

#######################################
# Downloads and verifies JetBrainsMono Nerd Font (~/.termux/font.ttf).
# Falls back gracefully on offline/network errors; fails closed on SHA-256 mismatch.
#######################################
termux_ui_install_font() {
  local tmp_base="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
  local tmp_font
  local dest_font="$HOME/.termux/font.ttf"

  mkdir -p "$tmp_base" "$HOME/.termux"

  if [[ -s "$dest_font" ]]; then
    local cur_sha
    cur_sha="$(sha256sum "$dest_font" | awk '{print $1}')"
    if [[ "$cur_sha" == "$ZEROG_FONT_SHA256" ]]; then
      echo "• Font: JetBrainsMono Nerd Font already verified"
      return 0
    fi
  fi

  umask 077
  tmp_font="$tmp_base/zerog-font-$$.ttf"
  if ! curl -fsSL --max-time 25 "$ZEROG_FONT_URL" -o "$tmp_font" 2>/dev/null; then
    rm -f "$tmp_font"
    echo "WARNING: Не удалось скачать JetBrainsMono Nerd Font (офлайн/таймаут). Используется текущий шрифт." >&2
    return 0
  fi

  if ! termux_ui_verify_font_sha256 "$tmp_font" "$ZEROG_FONT_SHA256"; then
    return 1
  fi

  mv -f "$tmp_font" "$dest_font"
  chmod 600 "$dest_font"
  echo "• Font: JetBrainsMono Nerd Font installed & verified (SHA-256)"
  return 0
}

#######################################
# Idempotently installs/updates managed ZeroG UI block in ~/.bashrc.
#######################################
termux_ui_apply_bashrc() {
  local tpl_dir
  local snippet_file
  local bashrc_file="$HOME/.bashrc"
  local tmp_base="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
  local tmp_bashrc

  tpl_dir="$(termux_ui_tpl_dir)"
  snippet_file="$tpl_dir/bashrc.snippet"

  if [[ ! -f "$snippet_file" ]]; then
    err "Не найден шаблон: $snippet_file"
    return 1
  fi

  mkdir -p "$tmp_base"
  umask 077
  tmp_bashrc="$tmp_base/zerog-bashrc-$$.tmp"

  if [[ -f "$bashrc_file" ]]; then
    awk -v start="$ZEROG_UI_START_MARKER" -v end="$ZEROG_UI_END_MARKER" '
      $0 == start { skip=1; next }
      $0 == end { skip=0; next }
      !skip { print }
    ' "$bashrc_file" > "$tmp_bashrc"
  else
    : > "$tmp_bashrc"
  fi

  {
    printf "\n%s\n" "$ZEROG_UI_START_MARKER"
    cat "$snippet_file"
    printf "%s\n" "$ZEROG_UI_END_MARKER"
  } >> "$tmp_bashrc"

  mv -f "$tmp_bashrc" "$bashrc_file"
  chmod 600 "$bashrc_file"
}

#######################################
# Installs Termux:Widget one-tap launcher scripts into ~/.shortcuts/.
#######################################
termux_ui_install_shortcuts() {
  local shortcuts_dir="$HOME/.shortcuts"

  mkdir -p "$shortcuts_dir"
  chmod 700 "$shortcuts_dir"

  cat << 'EOF' > "$shortcuts_dir/agy-chat.sh"
#!/data/data/com.termux/files/usr/bin/bash
exec "$HOME/taskmgr/bin/agy-smart"
EOF

  cat << 'EOF' > "$shortcuts_dir/zerog-card.sh"
#!/data/data/com.termux/files/usr/bin/bash
"$HOME/taskmgr/bin/0g" system card
printf "\nPress any key to close..."
read -r -n 1 _ || true
EOF

  cat << 'EOF' > "$shortcuts_dir/zerog-web.sh"
#!/data/data/com.termux/files/usr/bin/bash
"$HOME/taskmgr/bin/0g" web open
EOF

  cat << 'EOF' > "$shortcuts_dir/zerog-eco.sh"
#!/data/data/com.termux/files/usr/bin/bash
"$HOME/taskmgr/bin/0g" ai daemon stop >/dev/null 2>&1 || true
"$HOME/taskmgr/bin/0g" system eco
printf "\nPress any key to close..."
read -r -n 1 _ || true
EOF

  chmod 700 \
    "$shortcuts_dir/agy-chat.sh" \
    "$shortcuts_dir/zerog-card.sh" \
    "$shortcuts_dir/zerog-web.sh" \
    "$shortcuts_dir/zerog-eco.sh"
}

#######################################
# Switches Termux color theme (github-dark or amoled).
# Arguments:
#   $1 - Theme name
#######################################
termux_ui_theme() {
  local theme="${1:-}"
  local tpl_dir
  local color_tpl

  if [[ -z "$theme" ]]; then
    err "Укажите тему: 0g system ui theme <github-dark|amoled>"
    exit 2
  fi
  termux_ui_validate_theme "$theme" || exit 2

  tpl_dir="$(termux_ui_tpl_dir)"
  color_tpl="$tpl_dir/${theme}.colors.properties"
  if [[ ! -f "$color_tpl" ]]; then
    err "Не найден файл темы: $color_tpl"
    return 1
  fi

  mkdir -p "$HOME/.termux" "$HOME/.config/zerog"
  cp -f "$color_tpl" "$HOME/.termux/colors.properties"
  chmod 600 "$HOME/.termux/colors.properties"

  umask 077
  printf "%s\n" "$theme" > "$HOME/.config/zerog/ui_theme"
  chmod 600 "$HOME/.config/zerog/ui_theme"

  termux_ui_reload
  echo "✅ Termux theme set to: $theme"
}

#######################################
# Applies complete ZeroG Termux UI & shell ergonomics configuration.
# Arguments:
#   $@ - Flags (--theme=..., --skip-font, --no-shortcuts)
#######################################
termux_ui_apply() {
  local theme="github-dark"
  local skip_font=0
  local no_shortcuts=0
  local tpl_dir
  local backup_dir

  while (( $# > 0 )); do
    case "$1" in
      --theme=*)
        theme="${1#*=}"
        shift
        ;;
      --theme)
        theme="${2:-}"
        shift 2
        ;;
      --skip-font)
        skip_font=1
        shift
        ;;
      --no-shortcuts)
        no_shortcuts=1
        shift
        ;;
      -h|--help)
        show_help_system_ui
        return 0
        ;;
      *)
        err "Неизвестный флаг для '0g system ui apply': $1"
        exit 2
        ;;
    esac
  done

  termux_ui_validate_theme "$theme" || exit 2

  tpl_dir="$(termux_ui_tpl_dir)"
  if [[ ! -d "$tpl_dir" ]]; then
    err "Не найдена директория шаблонов: $tpl_dir"
    return 1
  fi

  backup_dir="$(termux_ui_backup)"
  echo "• Backup saved: $backup_dir"

  mkdir -p "$HOME/.termux" "$HOME/.config/zerog"
  cp -f "$tpl_dir/termux.properties" "$HOME/.termux/termux.properties"
  cp -f "$tpl_dir/${theme}.colors.properties" "$HOME/.termux/colors.properties"
  cp -f "$tpl_dir/inputrc" "$HOME/.inputrc"
  : > "$HOME/.hushlogin"
  chmod 600 "$HOME/.termux/termux.properties" "$HOME/.termux/colors.properties" "$HOME/.inputrc" "$HOME/.hushlogin"

  umask 077
  printf "%s\n" "$theme" > "$HOME/.config/zerog/ui_theme"
  chmod 600 "$HOME/.config/zerog/ui_theme"

  termux_ui_apply_bashrc

  if (( skip_font == 0 )); then
    termux_ui_install_font
  fi

  if (( no_shortcuts == 0 )); then
    termux_ui_install_shortcuts
  fi

  termux_ui_reload
  echo "✅ ZeroG Termux UI applied (theme=$theme). Open a new session or run 'source ~/.bashrc' for PS1."
}

#######################################
# Restores Termux & shell configs from the latest backup.
#######################################
termux_ui_restore() {
  local latest_ptr="$HOME/.config/zerog/termux_backup/latest"
  local backup_dir

  if [[ ! -f "$latest_ptr" ]]; then
    err "Резервная копия не найдена ($latest_ptr)"
    return 1
  fi

  backup_dir="$(cat "$latest_ptr")"
  if [[ -z "$backup_dir" ]] || [[ ! -d "$backup_dir" ]]; then
    err "Директория резервной копии недоступна: $backup_dir"
    return 1
  fi

  mkdir -p "$HOME/.termux"
  [[ -f "$backup_dir/termux.properties" ]] && cp -f "$backup_dir/termux.properties" "$HOME/.termux/termux.properties"
  [[ -f "$backup_dir/colors.properties" ]] && cp -f "$backup_dir/colors.properties" "$HOME/.termux/colors.properties"
  [[ -f "$backup_dir/font.ttf" ]] && cp -f "$backup_dir/font.ttf" "$HOME/.termux/font.ttf"
  [[ -f "$backup_dir/inputrc" ]] && cp -f "$backup_dir/inputrc" "$HOME/.inputrc"
  [[ -f "$backup_dir/bashrc" ]] && cp -f "$backup_dir/bashrc" "$HOME/.bashrc"
  if [[ -f "$backup_dir/hushlogin" ]]; then
    cp -f "$backup_dir/hushlogin" "$HOME/.hushlogin"
  else
    rm -f "$HOME/.hushlogin"
  fi

  termux_ui_reload
  echo "✅ Restored Termux UI configuration from: $backup_dir"
}

#######################################
# Displays current Termux UI configuration status (text or json).
# Arguments:
#   $@ - Flags (--format=text|json)
#######################################
termux_ui_status() {
  local format="text"

  while (( $# > 0 )); do
    case "$1" in
      --format=*)
        format="${1#*=}"
        shift
        ;;
      --format)
        format="${2:-text}"
        shift 2
        ;;
      --json)
        format="json"
        shift
        ;;
      -h|--help)
        show_help_system_ui
        return 0
        ;;
      *)
        err "Неизвестный флаг для '0g system ui status': $1"
        exit 2
        ;;
    esac
  done

  local theme="unset"
  [[ -f "$HOME/.config/zerog/ui_theme" ]] && theme="$(tr -d '\r\n' < "$HOME/.config/zerog/ui_theme")"

  local colors_ok="false"
  local props_ok="false"
  local font_ok="false"
  local bashrc_ok="false"
  local shortcuts_cnt=0

  [[ -f "$HOME/.termux/colors.properties" ]] && colors_ok="true"
  [[ -f "$HOME/.termux/termux.properties" ]] && props_ok="true"
  [[ -s "$HOME/.termux/font.ttf" ]] && font_ok="true"
  if [[ -f "$HOME/.bashrc" ]] && grep -q "^${ZEROG_UI_START_MARKER}$" "$HOME/.bashrc" 2>/dev/null; then
    bashrc_ok="true"
  fi
  if [[ -d "$HOME/.shortcuts" ]]; then
    local sc
    for sc in "$HOME/.shortcuts"/*.sh; do
      [[ -x "$sc" ]] && shortcuts_cnt=$((shortcuts_cnt + 1))
    done
  fi

  if [[ "$format" == "json" ]]; then
    ZEROG_UI_THEME="$theme" \
    ZEROG_UI_COLORS="$colors_ok" \
    ZEROG_UI_PROPS="$props_ok" \
    ZEROG_UI_FONT="$font_ok" \
    ZEROG_UI_BASHRC="$bashrc_ok" \
    ZEROG_UI_SHORTCUTS="$shortcuts_cnt" \
    qjs --std -e '
      const obj = {
        theme: std.getenv("ZEROG_UI_THEME") || "unset",
        colors_installed: std.getenv("ZEROG_UI_COLORS") === "true",
        properties_installed: std.getenv("ZEROG_UI_PROPS") === "true",
        font_installed: std.getenv("ZEROG_UI_FONT") === "true",
        bashrc_managed: std.getenv("ZEROG_UI_BASHRC") === "true",
        shortcuts_count: Number(std.getenv("ZEROG_UI_SHORTCUTS") || "0")
      };
      console.log(JSON.stringify(obj, null, 2));
    '
  else
    printf "ZeroG Termux UI Status:\n"
    printf "  • Theme:       %s\n" "$theme"
    printf "  • Colors:      %s\n" "$colors_ok"
    printf "  • Properties:  %s\n" "$props_ok"
    printf "  • Font (TTF):  %s\n" "$font_ok"
    printf "  • Bashrc PS1:  %s\n" "$bashrc_ok"
    printf "  • Shortcuts:   %s (%s)\n" "$shortcuts_cnt" "$HOME/.shortcuts"
  fi
}

#######################################
# Shows help text for `0g system ui`.
#######################################
show_help_system_ui() {
  cat << 'EOF'
Использование: 0g system ui COMMAND [--flag=VALUE]

Управление темой, шрифтом, панелью Extra Keys, ~/.inputrc, zero-fork PS1 и виджетами Termux.

Команды:
  apply [--theme=THEME] [--skip-font] [--no-shortcuts]
                                    Применить дизайн и эргономику Termux (с бэкапом)
  theme <github-dark|amoled>        Переключить цветовую палитру без сброса остальных настроек
  status [--format=text|json]       Показать статус конфигурации Termux UI
  restore                           Откатить конфигурацию из последней резервной копии

Темы:
  github-dark                       Палитра GitHub Dark (#0d1117), единая с Agent Viewer (по умолчанию)
  amoled                            Чистый чёрный фон (#000000) для экономии OLED-батареи
EOF
}

#######################################
# Dispatcher for `0g system ui`.
# Arguments:
#   $@ - Subcommand and options
#######################################
handle_termux_ui() {
  local sub="${1:-status}"
  shift || true

  case "$sub" in
    -h|--help|help)
      show_help_system_ui
      ;;
    apply)
      termux_ui_apply "$@"
      ;;
    theme)
      termux_ui_theme "$@"
      ;;
    status)
      termux_ui_status "$@"
      ;;
    restore)
      termux_ui_restore "$@"
      ;;
    *)
      err "Неизвестная подкоманда в группе 'system ui': $sub"
      show_help_system_ui >&2
      exit 2
      ;;
  esac
}
