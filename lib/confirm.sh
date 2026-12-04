#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/keys.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/theme.sh"

# Inline confirmation for existing stream-oriented forms/installers. No
# alternate screen, clearing, re-execution of a form, or captured credentials.
ui_confirm_inline() (
  local question="$1" answer='' yes=false status width=80 rows line selected active=false
  local previous_line='' previous_width=0
  if [[ ! -t 0 || ! -t 1 || -z "${TERM:-}" || "$TERM" == dumb || "${MENU_MODE:-}" == numeric ]]; then
    printf '%s [y/N]: ' "$question"
    IFS= read -r answer || return 1
    ui_is_yes "$answer"
    return "$?"
  fi
  ui_theme_init
  printf '%s\n' "$question"
  printf '%s\n' 'Left/Right Select | Enter Confirm | Esc Cancel'
  active=true
  trap 'if [[ "$active" == true ]]; then printf "\033[0m\033[?25h\n"; fi' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  printf '\033[?25l'
  while true; do
    read -r rows width < <(stty size 2>/dev/null) || width=80
    [[ "$width" =~ ^[0-9]+$ ]] || width=80
    (( width > 1 )) || width=80
    width=$((width-1))
    if [[ "$yes" == true ]]; then line='  No    [ Yes ]'; selected='[ Yes ]'
    else line='[ No ]    Yes'; selected='[ No ]'; fi
    line="${line:0:width}"
    line="${line/"$selected"/"$UI_SELECTED$selected$UI_RESET"}"
    if [[ "$line" != "$previous_line" || "$width" != "$previous_width" ]]; then
      printf '\r\033[K%s' "$line"
      previous_line="$line"; previous_width="$width"
    fi
    if ui_read_key; then :; else status=$?; (( status > 128 )) && continue; return 1; fi
    case "$UI_KEY" in
      left|n) yes=false ;;
      right|y) yes=true ;;
      enter) [[ "$yes" == true ]]; return "$?" ;;
      escape) return 1 ;;
    esac
  done
)
