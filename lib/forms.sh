#!/bin/bash
_form_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_form_lib/keys.sh"
source "$_form_lib/module-ui.sh"
unset _form_lib

# A heading and fields remain in the terminal history, including for live output.
ui_form_header() (
  local title="$1" line
  shift
  ui_module_init "$title"
  ui_module_header
  for line in "$@"; do printf '  %s\n' "$line"; done
  printf '\n'
)

# Assign the field only on Enter. Keep input out of stdout and terminal history.
ui_read_field() {
  local field_prompt="$1" field_output="$2" field_secret="${3:-false}" field_reply
  if [[ ! -t 0 || ! -t 1 || ! -t 2 || -z "${TERM:-}" || "$TERM" == dumb || "${MENU_MODE:-}" == numeric ]]; then
    if [[ "$field_secret" == true ]]; then
      IFS= read -r -s -p "$field_prompt" "$field_output" || return 1
      [[ ! -t 0 ]] || printf '\n'
    else
      IFS= read -r -p "$field_prompt" "$field_output" || return 1
    fi
    return 0
  fi
  field_reply=$(ui_read_field_terminal "$field_prompt" "$field_secret") || return 1
  printf -v "$field_output" '%s' "${field_reply%$'\001'}"
}

ui_read_field_terminal() (
  local field_prompt="$1" field_secret="$2" field_term
  local field_value='' field_key field_status field_cursor=0 field_rows field_width=80
  local field_space field_start field_visible field_previous=''
  exec 3>&1 1>&2
  field_term=$(stty -g) || return 1
  trap 'stty "$field_term"; printf "\n"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  stty -echo || return 1
  while true; do
    read -r field_rows field_width < <(stty size 2>/dev/null) || field_width=80
    (( field_width >= 20 )) || field_width=80
    field_space=$((field_width-1))
    if (( ${#field_prompt} > field_space-8 )); then
      printf '%s\n' "$field_prompt"
      field_prompt='> '
    fi
    if [[ "$field_secret" == true ]]; then
      field_visible="$field_prompt"
    else
      field_space=$((field_space-${#field_prompt}))
      field_start=$((field_cursor-field_space+1))
      (( field_start >= 0 )) || field_start=0
      field_visible="$field_prompt${field_value:field_start:field_space}"
      printf -v field_visible '%s\r%s' "$field_visible" "$field_prompt${field_value:field_start:field_cursor-field_start}"
    fi
    if [[ "$field_visible" != "$field_previous" ]]; then
      printf '\r\033[K%s' "$field_visible"
      field_previous="$field_visible"
    fi
    if ui_read_key 1 true; then field_key="$UI_KEY"
    else
      field_status=$?
      (( field_status > 128 )) && continue
      return 1
    fi
    case "$field_key" in
      enter) printf '%s\001' "$field_value" >&3; return 0 ;;
      escape|$'\004') return 1 ;;
      left) (( field_cursor == 0 )) || field_cursor=$((field_cursor-1)) ;;
      right) (( field_cursor == ${#field_value} )) || field_cursor=$((field_cursor+1)) ;;
      home|$'\001') field_cursor=0 ;;
      end|$'\005') field_cursor=${#field_value} ;;
      $'\025') field_value=''; field_cursor=0 ;;
      parent)
        if (( field_cursor > 0 )); then
          field_value="${field_value:0:field_cursor-1}${field_value:field_cursor}"
          field_cursor=$((field_cursor-1))
        fi ;;
      delete) field_value="${field_value:0:field_cursor}${field_value:field_cursor+1}" ;;
      [[:print:]])
        field_value="${field_value:0:field_cursor}$field_key${field_value:field_cursor}"
        field_cursor=$((field_cursor+1)) ;;
    esac
  done
)

ui_wait_return() {
  local status
  [[ -t 0 && -t 1 && -n "${TERM:-}" && "$TERM" != dumb && "${MENU_MODE:-}" != numeric ]] || return 0
  printf '\n%sQ / Esc back%s\n' "$UI_ACCENT" "$UI_RESET"
  while true; do
    if ui_read_key; then
      case "$UI_KEY" in q|escape) return 0 ;; esac
    else status=$?; (( status > 128 )) || return 0
    fi
  done
}
