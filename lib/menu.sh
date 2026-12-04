#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/keys.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/screen.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/theme.sh"

# title, default, context, key/label pairs. Leading ! marks a sensitive key.
ui_menu_select_impl() {
  local title="$1" default="$2" context="$3"
  shift 3
  local -a keys=() labels=() sensitive=()
  local i selected=0 choice status width=80 rows=24 padding line prefix next
  local offset=0 height separator marker row_color help_context
  local frame UI_SCREEN_GEOMETRY=""
  local -a UI_SCREEN_LINES=()
  ui_theme_init
  local reset="$UI_RESET" accent="$UI_ACCENT" highlight="$UI_SELECTED"
  local title_color="$UI_TITLE" muted="$UI_MUTED"
  local danger="$UI_ERROR" danger_selected="$UI_DANGER_SELECTED"
  MENU_SELECTED=""
  (( $# > 0 && $# % 2 == 0 )) || return 1
  while (( $# > 0 )); do
    if [[ "$1" == !* ]]; then sensitive+=(true); keys+=("${1#!}")
    else sensitive+=(false); keys+=("$1"); fi
    labels+=("$2"); shift 2
  done
  for i in "${!keys[@]}"; do [[ "${keys[$i]}" == "$default" ]] && selected=$i; done
  if [[ ! -t 0 || ! -t 1 || -z "${TERM:-}" || "$TERM" == dumb || "${MENU_MODE:-}" == numeric ]]; then
    printf '%s\n%s\n' "$title" "$context"
    for i in "${!keys[@]}"; do
      marker=""; [[ "${sensitive[$i]}" == true ]] && marker='[!] '
      printf ' %2s) %s%s\n' "${keys[$i]}" "$marker" "${labels[$i]}"
    done
    while read -r -p "Select an option [$default]: " choice; do
      choice="${choice:-$default}"
      for i in "${!keys[@]}"; do
        if [[ "$choice" == "${keys[$i]}" ]]; then MENU_SELECTED="$choice"; return 0; fi
      done
      echo 'Invalid option.'
    done
    return 1
  fi
  while true; do
    read -r rows width < <(stty size 2>/dev/null) || { rows=24; width=80; }
    (( rows > 0 )) || rows=24
    (( width > 0 )) || width=80
    (( width >= 20 )) || width=20
    width=$((width-1))
    height=$((rows-11)); (( height > 0 )) || height=1
    (( selected >= offset )) || offset=$selected
    (( selected < offset+height )) || offset=$((selected-height+1))
    printf -v separator '%*s' "$width" ''; separator="${separator// /─}"
    line="${title:0:width}"; padding=$(((width-${#line})/2))
    frame=$(
      printf '%s%*s%s%*s%s\n\n' "$title_color" "$padding" '' "$line" "$((width-padding-${#line}))" '' "$reset"
      help_context="${context:-Select an option to continue}"
      printf ' %s%.*s%s\n' "$accent" "$((width-1))" "$help_context" "$reset"
      printf '%s%s%s\n\n' "$muted" "$separator" "$reset"
      for ((i=offset; i<offset+height && i<${#keys[@]}; i++)); do
        marker='   '; row_color=""
        if [[ "${keys[$i]}" == 0 ]]; then
          printf '%s%s%s\n' "$muted" "$separator" "$reset"
          marker='<- '; row_color="$muted"
        elif [[ "${sensitive[$i]}" == true ]]; then marker='[!]'; row_color="$danger"; fi
        printf -v line '   %2s) %s %s' "${keys[$i]}" "$marker" "${labels[$i]}"
        if (( i == selected )); then
          row_color="$highlight"
          [[ "${sensitive[$i]}" == true ]] && row_color="$danger_selected"
          line=">${line:1}"
        fi
        printf '%s%-*.*s%s\n' "$row_color" "$width" "$width" "$line" "$reset"
      done
      printf '\n%s%s%s\n' "$muted" "$separator" "$reset"
      printf '%s%.*s%s\n' "$accent" "$width" '↑↓ select | Enter execute | Key shortcut | Esc back/exit' "$reset"
      printf '%s%.*s%s\n' "$muted" "$width" "Option $((selected+1))/${#keys[@]} · [!] sensitive action" "$reset"
    )
    ui_render_frame "$frame" "$rows:$width"
    if ui_read_key; then :; else status=$?; (( status > 128 )) && continue; return 1; fi
    case "$UI_KEY" in
      up|k) selected=$(((selected+${#keys[@]}-1)%${#keys[@]})) ;;
      down|j) selected=$(((selected+1)%${#keys[@]})) ;;
      home) selected=0 ;;
      end) selected=$((${#keys[@]}-1)) ;;
      enter) MENU_SELECTED="${keys[$selected]}"; return 0 ;;
      escape) MENU_SELECTED=0; return 0 ;;
      *)
        choice="$UI_KEY"; prefix=false
        for i in "${!keys[@]}"; do [[ "${keys[$i]}" == "$choice"?* ]] && prefix=true; done
        if [[ "$prefix" == true && "$choice" == [0-9] ]]; then
          if IFS= read -r -s -n 1 -t 0.4 next; then
            case "$next" in
              [0-9]) choice+="$next" ;;
              ''|$'\r') ;;
              $'\e') MENU_SELECTED=0; return 0 ;;
              *) continue ;;
            esac
          fi
        fi
        for i in "${!keys[@]}"; do
          if [[ "$choice" == "${keys[$i]}" ]]; then MENU_SELECTED="$choice"; return 0; fi
        done ;;
    esac
  done
}

ui_menu_select() {
  local result status=0
  MENU_SELECTED=""
  if [[ ! -t 0 || ! -t 1 || -z "${TERM:-}" || "$TERM" == dumb || "${MENU_MODE:-}" == numeric ]]; then
    ui_menu_select_impl "$@"; return "$?"
  fi
  result=$(
    exec 3>&1
    exec 1>&2
    trap 'if [[ "${UI_MENU_NESTED:-0}" == 1 ]]; then printf "\033[0m"; else printf "\033[0m\033[?25h\033[?1049l"; fi' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    [[ "${UI_MENU_NESTED:-0}" == 1 ]] || printf '\033[?1049h'
    if ui_menu_select_impl "$@"; then printf '%s' "$MENU_SELECTED" >&3
    else exit "$?"; fi
  ) || status=$?
  (( status == 0 )) || return "$status"
  [[ -n "$result" ]] || return 1
  MENU_SELECTED="$result"
}
