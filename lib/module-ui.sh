#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/theme.sh"

# Stream-oriented UI: no clearing, alternate screen or command capture.
# Detect terminal/color support before a module redirects output through tee.
ui_module_init() {
  UI_MODULE_NAME="$1"
  UI_MODULE_TTY=false
  [[ -t 1 ]] && UI_MODULE_TTY=true
  ui_theme_init
  UI_MODULE_RESET=""; UI_MODULE_TITLE=""; UI_MODULE_INFO=""
  UI_MODULE_OK=""; UI_MODULE_WARN=""; UI_MODULE_ERROR=""; UI_MODULE_MUTED=""
  if [[ "$UI_MODULE_TTY" == true && -z "${NO_COLOR:-}" ]]; then
    UI_MODULE_RESET="$UI_RESET"; UI_MODULE_TITLE="$UI_TITLE"
    UI_MODULE_INFO="$UI_ACCENT"; UI_MODULE_OK="$UI_SUCCESS"
    UI_MODULE_WARN="$UI_WARNING"; UI_MODULE_ERROR="$UI_ERROR"
    UI_MODULE_MUTED="$UI_MUTED"
  fi
}

ui_module_width() {
  local rows=24 width="${COLUMNS:-80}"
  if [[ "${UI_MODULE_TTY:-false}" == true && -t 0 ]]; then
    read -r rows width < <(stty size 2>/dev/null) || width=80
  fi
  [[ "$width" =~ ^[0-9]{1,4}$ ]] || width=80
  width=$((10#$width))
  (( width > 0 )) || width=80
  (( width >= 20 )) || width=20
  (( width <= 120 )) || width=120
  printf '%s' "$((width-1))"
}

ui_module_header() {
  local width text="${UI_MODULE_NAME}" part padding
  width=$(ui_module_width)
  printf '\n'
  while [[ -n "$text" ]]; do
    part="${text:0:width}"; text="${text:width}"
    padding=$(((width-${#part})/2))
    printf '%s%*s%s%*s%s\n' "$UI_MODULE_TITLE" "$padding" '' "$part" "$((width-padding-${#part}))" '' "$UI_MODULE_RESET"
  done
  printf '\n'
}

ui_module_section() {
  local width line text="$1" part
  width=$(ui_module_width)
  printf -v line '%*s' "$width" ''; line="${line// /─}"
  printf '\n%s%s%s\n' "$UI_MODULE_MUTED" "$line" "$UI_MODULE_RESET"
  while [[ -n "$text" ]]; do
    part="${text:0:width-2}"; text="${text:width-2}"
    printf '%s  %s%s\n' "$UI_MODULE_INFO" "$part" "$UI_MODULE_RESET"
  done
  printf '%s%s%s\n' "$UI_MODULE_MUTED" "$line" "$UI_MODULE_RESET"
}

ui_module_log() {
  local tag="$1" color="$2" message="$3"
  printf '  %s%-7s%s %s\n' "$color" "[$tag]" "$UI_MODULE_RESET" "$message"
}
ui_module_info() { ui_module_log INFO "$UI_MODULE_INFO" "$1"; }
ui_module_ok() { ui_module_log OK "$UI_MODULE_OK" "$1"; }
ui_module_warn() { ui_module_log WARN "$UI_MODULE_WARN" "$1"; }
ui_module_error() { ui_module_log ERROR "$UI_MODULE_ERROR" "$1"; }

ui_module_summary() {
  ui_module_section "$1"
  shift
  while (( $# >= 2 )); do
    printf '  %s%-14s%s %s\n' "$UI_MODULE_INFO" "$1:" "$UI_MODULE_RESET" "$2"
    shift 2
  done
}
