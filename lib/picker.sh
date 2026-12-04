#!/bin/bash
# The caller provides ui_picker_list BACKEND PATH, returning normalized Entries.
_picker_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_picker_lib/forms.sh"
source "$_picker_lib/screen.sh"
unset _picker_lib

ui_picker_manual() {
  local backend="$1" mode="$2" path parent listing kind
  ui_read_field 'Absolute path: ' path || return 1
  [[ "$path" == /* ]] || return 1
  while [[ "$path" != / && "$path" == */ ]]; do path="${path%/}"; done
  if [[ "$mode" == destination ]]; then
    [[ "$path" != / && "${path##*/}" != . && "${path##*/}" != .. ]] || return 1
  elif [[ "$path" == / ]]; then
    [[ "$mode" != file ]] || return 1
  else
    parent="${path%/*}"
    listing=$(ui_picker_list "$backend" "${parent:-/}") || return 1
    kind=$(jq -r --arg name "${path##*/}" '.Entries[]? | select(.Name == $name) | .Type' <<< "$listing") || return 1
    case "$mode:$kind" in dir:1|file:0|any:0|any:1) ;; *) return 1 ;; esac
  fi
  printf '%s\001' "$path" >&3
}

ui_picker() (
  local backend="$1" mode="$2" dir="$3" default_name="${4:-}"
  local terminal=false alternate=false status key='' listing name kind current title line frame
  local rows cols width height padding i selected=0 offset=0 refresh=true message=''
  local number size last_dir='' parent_number="${UI_PICKER_PARENT_NUMBER:-0}"
  local UI_SCREEN_GEOMETRY=''
  local -a UI_SCREEN_LINES=() entries=() labels=() names=() kinds=()
  exec 3>&1 1>&2
  while [[ "$dir" != / && "$dir" == */ ]]; do dir="${dir%/}"; done
  title="Select $backend ($mode)"
  [[ "$mode" != destination ]] || title='Select mfs destination'
  if [[ -t 0 && -t 1 && -n "${TERM:-}" && "$TERM" != dumb &&
        "${MENU_MODE:-}" != numeric && "${MFS_BROWSER_MODE:-}" != numeric ]]; then
    terminal=true
    trap 'printf "\033[0m\033[?25h"; [[ "$alternate" == false ]] || printf "\033[?1049l"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
  fi

  while true; do
    if [[ "$refresh" == true ]]; then
      if ! listing=$(ui_picker_list "$backend" "$dir"); then
        printf -v message '[ERROR] Could not list directory: %q' "$dir"
        if [[ -z "$last_dir" || "$last_dir" == "$dir" ]]; then printf '%s\n' "$message"; return 1; fi
        dir="$last_dir"; selected=0; offset=0
        continue
      fi
      if [[ "$terminal" == true && -z "$last_dir" ]]; then
        if [[ "${UI_PICKER_NESTED:-0}" != 1 ]]; then alternate=true; printf '\033[?1049h'; fi
        printf '\033[?25l'
      fi
      last_dir="$dir"
      mapfile -d '' -t entries < <(jq -rj --arg mode "$mode" '
        (.Entries // [] | sort_by(.Type != 1, .Name))[] |
        select(.Type == 1 or (.Type == 0 and $mode != "dir" and $mode != "destination")) |
        .Name, "\u0000", (.Type | tostring), "\u0000", ((.Size // 0) | tostring), "\u0000"' <<< "$listing")
      names=(); kinds=(); labels=()
      for ((i=0; i<${#entries[@]}; i+=3)); do
        name="${entries[i]}"; kind="${entries[i+1]}"; size="${entries[i+2]}"
        names+=("$name"); kinds+=("$kind")
        if [[ "$kind" == 1 ]]; then
          printf -v line 'DIR   %10s  %q' '-' "$name"
        else
          printf -v line 'FILE  %10s  %q' "$size" "$name"
        fi
        labels+=("$line")
      done
      refresh=false
    fi

    printf -v current '%q' "$dir"
    if [[ "$terminal" == true ]]; then
      read -r rows cols < <(stty size 2>/dev/null) || { rows=24; cols=80; }
      (( rows > 0 && cols > 0 )) || { rows=24; cols=80; }
      width=$((cols-1)); (( width > 0 )) || width=1
      height=$((rows-6)); (( height > 0 )) || height=1
      (( selected >= offset )) || offset=$selected
      (( selected < offset+height )) || offset=$((selected-height+1))
      line="${title:0:width}"; padding=$(((width-${#line})/2))
      frame=$(
        printf '%s%*s%s%*s%s\n' "$UI_TITLE" "$padding" '' "$line" "$((width-padding-${#line}))" '' "$UI_RESET"
        printf '%s%.*s%s\n' "$UI_ACCENT" "$width" "Path: $current" "$UI_RESET"
        printf '%.*s\n' "$width" 'Type        Size  Name'
        for ((i=offset; i<offset+height; i++)); do
          if [[ -n "${labels[i]:-}" && "$i" == "$selected" ]]; then printf '%s' "$UI_SELECTED"
          elif [[ "${kinds[i]:-}" == 1 ]]; then printf '%s' "$UI_ACCENT"; fi
          printf '%.*s%s\n' "$width" "${labels[i]:-}" "$UI_RESET"
        done
        printf '%.*s\n' "$width" '↑↓ select | Enter open/select | Backspace parent'
        if [[ "$mode" == file ]]; then line='P manual path | Esc cancel'
        else line='S select folder | P manual path | Esc cancel'; fi
        printf '%.*s\n' "$width" "$line"
        printf '%s%.*s%s\n' "$UI_WARNING" "$width" "${message:- }" "$UI_RESET"
      )
      ui_render_frame "$frame" "$rows:$cols"
      if ui_read_key; then key="$UI_KEY"
      else status=$?; (( status > 128 )) && continue; return 1; fi
    else
      printf '\n%s\nPath: %s\n' "$title" "$current"
      if (( parent_number )); then printf '    1) ..\n'; fi
      for i in "${!labels[@]}"; do printf ' %4d) %s\n' "$((i+1+parent_number))" "${labels[i]}"; done
      [[ "$mode" == file ]] || printf '%s\n' 'S select current folder'
      printf '%s\n' '.. parent | P manual path | 0 cancel'
      [[ -z "$message" ]] || printf '%s\n' "$message"
      IFS= read -r -p 'Selection: ' key || return 1
      if [[ "$key" == .. || ( "$key" == 1 && "$parent_number" == 1 ) ]]; then key=parent
      elif [[ "$key" =~ ^[0-9]{1,6}$ ]] && (( 10#$key > parent_number && 10#$key <= ${#names[@]}+parent_number )); then
        number=$((10#$key))
        selected=$((number-1-parent_number)); key=enter
      fi
      key="${key,,}"
    fi

    case "$key" in
      escape|q|0) return 1 ;;
      up|k) (( selected <= 0 )) || selected=$((selected-1)) ;;
      down|j) (( selected+1 >= ${#names[@]} )) || selected=$((selected+1)) ;;
      pageup) selected=$((selected-height)); (( selected >= 0 )) || selected=0 ;;
      pagedown|end)
        if [[ "$key" == end ]]; then selected=${#names[@]}; else selected=$((selected+height)); fi
        (( selected < ${#names[@]} )) || selected=$(("${#names[@]}"-1))
        (( selected >= 0 )) || selected=0 ;;
      home) selected=0 ;;
      parent)
        dir="${dir%/*}"; dir="${dir:-/}"
        selected=0; offset=0; refresh=true; message='' ;;
      p|m)
        if [[ "$terminal" == true ]]; then printf '\033[?25h\n'; fi
        if ui_picker_manual "$backend" "$mode"; then return 0; fi
        if [[ "$terminal" == true ]]; then printf '\033[?25l'; UI_SCREEN_GEOMETRY=''; fi
        message='Path unavailable, invalid, or cancelled.' ;;
      s)
        [[ "$mode" != file ]] || continue
        if [[ "$mode" == destination ]]; then printf '%s/%s\001' "${dir%/}" "$default_name" >&3
        else printf '%s\001' "$dir" >&3; fi
        return 0 ;;
      enter)
        [[ -n "${names[selected]:-}" ]] || continue
        if [[ "${kinds[selected]}" == 1 ]]; then
          dir="${dir%/}/${names[selected]}"
          selected=0; offset=0; refresh=true; message=''
        else
          printf '%s/%s\001' "${dir%/}" "${names[selected]}" >&3
          return 0
        fi ;;
    esac
  done
)
