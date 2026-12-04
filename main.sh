#!/bin/bash

# ──────────────────────────────
#  Colors — using $'...' so escape codes work without echo -e
# ──────────────────────────────
GREEN=$'\033[1;32m'
CYAN=$'\033[1;36m'
YELLOW=$'\033[1;33m'
RED=$'\033[1;31m'
RESET=$'\033[0m'

# ──────────────────────────────
#  Load config.conf
# ──────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.conf"

source "$SCRIPT_DIR/lib/api.sh"
source "$SCRIPT_DIR/lib/transfers.sh"
source "$SCRIPT_DIR/lib/config.sh"
source "$SCRIPT_DIR/lib/menu.sh"
source "$SCRIPT_DIR/lib/results.sh"
source "$SCRIPT_DIR/lib/picker.sh"
source "$SCRIPT_DIR/lib/confirm.sh"
source "$SCRIPT_DIR/lib/dual-pane-ui.sh"
source "$SCRIPT_DIR/lib/explorer-details.sh"
source "$SCRIPT_DIR/lib/explorer-actions.sh"
source "$SCRIPT_DIR/lib/connection.sh"
source "$SCRIPT_DIR/lib/commands.sh"
GREEN="$UI_SUCCESS"
CYAN="$UI_ACCENT"
YELLOW="$UI_WARNING"
RED="$UI_ERROR"
RESET="$UI_RESET"

# ──────────────────────────────
#  UI utilities
# ──────────────────────────────
pause() { ui_wait_return; }
ask()   { read -r -p "$1" "$2"; }

ui_picker_list() {
  if [[ "$1" == local ]]; then dual_local_list "$2"; else dual_rpc_list "$2"; fi
}

seleccionar_ruta() {
  local mode=file result
  RUTA_SELECCIONADA=''
  [[ "${1:-file}" != directory ]] || mode=dir
  result=$(UI_PICKER_PARENT_NUMBER=1 ui_picker local "$mode" "${2:-/home}") || return 1
  RUTA_SELECCIONADA="${result%$'\001'}"
}

seleccionar_mfs() {
  local result
  MFS_SELECCIONADO=''
  result=$(UI_PICKER_PARENT_NUMBER=1 ui_picker mfs destination "${2:-/}" "${1:-}") || return 1
  MFS_SELECCIONADO="${result%$'\001'}"
}

seleccionar_mfs_origen() {
  local result
  MFS_ORIGEN=''
  result=$(UI_PICKER_PARENT_NUMBER=1 ui_picker mfs any "${1:-/}") || return 1
  MFS_ORIGEN="${result%$'\001'}"
}

# ══════════════════════════════════════════════
#  MENUS
# ══════════════════════════════════════════════
source "$SCRIPT_DIR/menus/menu_node.sh"
source "$SCRIPT_DIR/menus/menu_files.sh"
source "$SCRIPT_DIR/menus/menu_mfs.sh"
source "$SCRIPT_DIR/menus/menu_pins.sh"
source "$SCRIPT_DIR/menus/menu_network.sh"
source "$SCRIPT_DIR/menus/menu_repo.sh"
source "$SCRIPT_DIR/menus/menu_ipns.sh"
source "$SCRIPT_DIR/menus/menu_custom.sh"
profile=default
if [[ "${1:-}" == --profile ]]; then
  [[ $# -ge 2 ]] || { cli_usage >&2; exit 2; }
  profile="$2"
  profile_file "$profile" >/dev/null || {
    printf '[ERROR] Invalid profile name.\n' >&2
    exit 2
  }
  shift 2
fi
if (( $# )); then
  cli_run "$profile" "$@"
  exit $?
fi
if ! command -v jq >/dev/null || ! command -v curl >/dev/null; then
  printf '[ERROR] IPFS HTTP CLI requires curl and jq.\n' >&2
  exit 1
fi
load_config "$profile" true || exit 1
CONNECTION_STATUS='Unverified'
if [[ -t 0 && -t 1 ]]; then check_connection || :; fi
# ══════════════════════════════════════════════
#  MAIN MENU
# ══════════════════════════════════════════════
while true; do
  if ! ui_menu_select 'IPFS HTTP CLI' 9 "$ACTIVE_PROFILE | $CONNECTION_STATUS | $IPFS_API_URL" \
    9 'Local -> MFS Explorer' \
    1 'Node information' 2 'Files / CID tools' 3 'MFS tools' \
    4 'Pins' 5 'Network / Swarm' 6 'Repository and GC' 7 'IPNS and keys' \
    8 'Custom command' p 'Connection profiles' 0 'Exit'; then exit 0; fi
  opt="$MENU_SELECTED"
  case $opt in
    1) menu_node ;;
    2) menu_files ;;
    3) menu_mfs ;;
    4) menu_pins ;;
    5) menu_network ;;
    6) menu_repo ;;
    7) menu_ipns ;;
    8) menu_custom ;;
    9) navegar_dos_pane ;;
    p) menu_connections ;;
    0) echo ""; exit 0 ;;
    *) echo "${RED}Invalid option${RESET}"; sleep 1 ;;
  esac
done
