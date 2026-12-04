#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/lib/menu.sh"
source "$ROOT/lib/results.sh"
MENU_MODE=numeric
ui_menu_select Test 0 '' 1 Query '!2' Sensitive 10 Export 11 Import 0 Back <<< '11' >/dev/null
[[ "$MENU_SELECTED" == 11 ]]
ui_menu_select Test 0 '' 1 Query '!2' Sensitive 0 Back <<< '2' >/dev/null
[[ "$MENU_SELECTED" == 2 ]]
if ui_menu_select Test 0 '' 1 Query 0 Back </dev/null >/dev/null; then exit 1; fi
NO_COLOR=1
ui_theme_init
[[ -z "$UI_TITLE$UI_ACCENT$UI_WARNING$UI_SUCCESS$UI_ERROR" && -n "$UI_SELECTED" ]]
output=$(ui_show_result Test printf 'unchanged output\n')
[[ "$output" == 'unchanged output' ]]
fail() { printf 'expected error'; return 7; }
status=0
output=$(ui_show_result Test fail) || status=$?
[[ "$status" == 7 && "$output" == 'expected error' ]]
echo 'OK: numeric fallback, 10/11 keys, sensitivity, NO_COLOR and result status.'
