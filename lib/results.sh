#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/keys.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/screen.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/theme.sh"

# Presentation for finite output only. The supplied command executes once.
ui_show_result() (
  local title="$1" status=0 rows cols width height offset=0 line i key_status
  local frame UI_SCREEN_GEOMETRY="" heading padding work active=false last_width=0 count=1 nested="${UI_RESULT_NESTED:-0}"
  local -a visible=() UI_SCREEN_LINES=()
  ui_theme_init
  local reset="$UI_RESET" accent="$UI_ACCENT" title_color="$UI_TITLE" status_color badge
  shift
  umask 077
  work=$(mktemp -d "${TMPDIR:-/tmp}/ipfs-result.XXXXXXXX") || return 1
  trap 'rm -rf -- "$work"; if [[ "$active" == true ]]; then printf "\033[0m\033[?25h"; [[ "$nested" == 1 ]] || printf "\033[?1049l"; fi' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  "$@" > "$work/output" 2>&1 || status=$?
  if [[ ! -t 0 || ! -t 1 || -z "${TERM:-}" || "$TERM" == dumb ]]; then
    cat "$work/output"; return "$status"
  fi
  # A successful helper exit does not necessarily mean HTTP/RPC success.
  badge='[INFO] Output captured'; status_color="$UI_ACCENT"
  (( status == 0 )) || { badge="[ERROR] Exit code: $status"; status_color="$UI_ERROR"; }
  active=true
  [[ "$nested" == 1 ]] || printf '\033[?1049h'
  printf '\033[?25l'
  while true; do
    rows=24; cols=80
    read -r rows cols < <(stty size 2>/dev/null) || { rows=24; cols=80; }
    (( rows > 0 )) || rows=24
    (( cols >= 20 )) || cols=80
    width=$((cols-1)); height=$((rows-5)); (( height > 0 )) || height=1
    if (( width != last_width )); then
      : > "$work/wrapped"
      while IFS= read -r line || [[ -n "$line" ]]; do
        while (( ${#line} > width )); do
          printf '%s\n' "${line:0:width}" >> "$work/wrapped"; line="${line:width}"
        done
        printf '%s\n' "$line" >> "$work/wrapped"
      done < "$work/output"
      [[ -s "$work/wrapped" ]] || printf '(No output)\n' > "$work/wrapped"
      count=$(wc -l < "$work/wrapped"); last_width=$width
    fi
    (( offset < count )) || offset=$((count-1))
    (( offset >= 0 )) || offset=0
    mapfile -t visible < <(sed -n "$((offset+1)),$((offset+height))p" "$work/wrapped")
    heading="${title:0:width}"; padding=$(((width-${#heading})/2))
    frame=$(
      printf '%s%*s%s%*s%s\n\n' "$title_color" "$padding" '' "$heading" "$((width-padding-${#heading}))" '' "$reset"
      for ((i=0; i<height; i++)); do printf '%s\n' "${visible[$i]:-}"; done
      printf '%s%.*s%s\n' "$accent" "$width" '↑↓ / PgUp PgDn scroll | Home/End | Q / Esc back' "$reset"
      printf '%s%.*s%s' "$status_color" "$width" "Line $((offset+1))/$count | $badge" "$reset"
    )
    ui_render_frame "$frame" "$rows:$cols"
    if ui_read_key; then :; else key_status=$?; (( key_status > 128 )) && continue; return "$status"; fi
    case "$UI_KEY" in
      q|escape) return "$status" ;;
      up|k) (( offset > 0 )) && offset=$((offset-1)) ;;
      down|j) (( offset+height < count )) && offset=$((offset+1)) ;;
      pageup) offset=$((offset-height)); (( offset >= 0 )) || offset=0 ;;
      pagedown) offset=$((offset+height)); (( offset+height <= count )) || offset=$((count-height)); (( offset >= 0 )) || offset=0 ;;
      home) offset=0 ;;
      end) offset=$((count-height)); (( offset >= 0 )) || offset=0 ;;
    esac
  done
)
