#!/bin/bash

ui_read_key() {
  local char rest="" next read_timeout="${1:-1}" preserve_case="${2:-false}"
  UI_KEY=""
  if IFS= read -r -s -n 1 -t "$read_timeout" char; then :; else return "$?"; fi
  case "$char" in
    $'\e')
      if IFS= read -r -s -n 1 -t 0.4 next; then
        rest="$next"
        if [[ "$next" == '[' || "$next" == O ]]; then
          while IFS= read -r -s -n 1 -t 0.4 next; do
            rest+="$next"
            [[ "$next" == [a-zA-Z~] || ${#rest} -ge 12 ]] && break
          done
        fi
      fi
      case "$rest" in
        '[A'|OA) UI_KEY=up ;;
        '[B'|OB) UI_KEY=down ;;
        '[C'|OC) UI_KEY=right ;;
        '[D'|OD) UI_KEY=left ;;
        '[5~'|'[5;'*'~') UI_KEY=pageup ;;
        '[6~'|'[6;'*'~') UI_KEY=pagedown ;;
        '[H'|OH|'[1~') UI_KEY=home ;;
        '[F'|OF|'[4~') UI_KEY=end ;;
        '[3~') UI_KEY=delete ;;
        '') UI_KEY=escape ;;
        *) UI_KEY=unknown ;;
      esac ;;
    ''|$'\r') UI_KEY=enter ;;
    $'\177'|$'\b') UI_KEY=parent ;;
    *) if [[ "$preserve_case" == true ]]; then UI_KEY="$char"; else UI_KEY="${char,,}"; fi ;;
  esac
}
