#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
XDG_CONFIG_HOME="$work/config"
source lib/api.sh
source lib/config.sh
source lib/menu.sh
source lib/results.sh
source lib/dual-pane-ui.sh
source lib/explorer-actions.sh

CONFIG_FILE="$work/config.conf"
profile_save_gateway default https://gateway.example.test/path/
profile_save_gateway other https://other.example.test/
profile_load_gateway default
[[ "$IPFS_GATEWAY_URL" == https://gateway.example.test/path ]]
profile_load_gateway other
[[ "$IPFS_GATEWAY_URL" == https://other.example.test ]]
profile_load_gateway missing
[[ -z "$IPFS_GATEWAY_URL" ]]
if profile_save_gateway default https://secret@gateway.example.test; then exit 1; fi

(
  explorer_action_menu() { MENU_SELECTED=1; }
  explorer_clipboard() { printf '%s\n' "$1"; }
  explorer_action_view() { :; }
  profile_load_gateway default
  [[ $(explorer_show_link ipfs testCID) == https://gateway.example.test/path/ipfs/testCID ]]
  profile_load_gateway missing
  [[ $(explorer_show_link ipns key123) == ipns://key123 ]]
)

# Exercise backend safeguards without calling a configured node.
(
  dual_rpc_stat() { printf 'testCID 0 directory\n'; }
  dual_rpc_copy() { printf 'copy %s %s %s\n' "$@" >> "$work/ops"; }
  dual_rpc_remove() { printf 'remove %s %s\n' "$@" >> "$work/ops"; }
  if dual_rpc_transfer mv /left/dir /left/dir/child 1; then exit 1; fi
  if dual_rpc_transfer cp /left/dir /right/dir 0; then exit 1; fi
  [[ ! -e "$work/ops" ]]
  dual_rpc_transfer cp /left/dir /right/dir 1
  [[ $(cat -- "$work/ops") == 'copy testCID /right/dir 1' ]]
  dual_rpc_transfer mv /left/dir /right/renamed 1
  grep -qx 'remove /left/dir 1' "$work/ops"

  dual_rpc_remove() { return 1; }
  status=0
  dual_rpc_transfer mv /left/dir /right/partial 1 || status=$?
  [[ "$status" == 2 ]]
)

# Navigate both MFS slots, transfer both ways, and toggle back without losing paths.
(
  dual_rpc_list() {
    case "$1" in
      /) printf '{"Entries":[{"Name":"left","Type":1},{"Name":"right","Type":1}]}\n' ;;
      /left|/right) printf '{"Entries":[{"Name":"note.txt","Type":0,"Size":3}]}\n' ;;
      *) return 1 ;;
    esac
  }
  dual_rpc_transfer() { printf '%s %s %s %s\n' "$@" >> "$work/panes"; }
  explorer_mfs_actions() { printf 'ACTION: %s %s\n' "$1" "$2"; }
  mkdir -- "$work/local"
  dual_panel_numeric "$work/local" / > "$work/numeric" <<'INPUT'
W
L 1
M 2
C L 1
C M 1
X L 1
W
W
Q
INPUT
  grep -qx 'cp /left/note.txt /right/note.txt 0' "$work/panes"
  grep -qx 'cp /right/note.txt /left/note.txt 0' "$work/panes"
  grep -q 'ACTION: /left/note.txt 0' "$work/numeric"
  [[ $(grep -c '^MFS LEFT: /left$' "$work/numeric") -ge 2 ]]
  [[ $(grep -c '^MFS RIGHT: /right$' "$work/numeric") -ge 2 ]]
)

# Existing IPNS updates are gated by confirmation and a second resolution.
(
  DUAL_PANEL_MODE=mfs
  local_dir=/left mfs_dir=/right active=local
  local_names=(note.txt)
  local_marks=(note.txt conflict.txt) local_mark_types=(0 0)
  dual_rpc_list() {
    if [[ "$1" == /left ]]; then
      printf '{"Entries":[{"Name":"note.txt","Type":0},{"Name":"conflict.txt","Type":0}]}\n'
    else
      printf '{"Entries":[{"Name":"conflict.txt","Type":0}]}\n'
    fi
  }
  dual_rpc_transfer() { printf '%s %s %s %s\n' "$@" >> "$work/batch"; }
  dual_panel_batch_ask() { DUAL_PANEL_BATCH_ANSWER=s; }
  dual_panel_batch_view() { printf '%s\n' "$2" > "$work/batch-result"; }
  dual_panel_run_batch cp local
  [[ $(cat "$work/batch") == 'cp /left/note.txt /right/note.txt 0' ]]
  [[ "${local_marks[*]}" == conflict.txt ]]
  grep -q 'SKIPPED existing destination: conflict.txt' "$work/batch-result"
)

# Existing IPNS updates are gated by confirmation and a second resolution.
(
  explorer_pick_key() { ACTION_KEY_ID=key123; }
  explorer_action_view() { printf '%s %s\n' "$1" "$2"; }
  explorer_ipns_resolve() {
    if [[ "${resolve_ok:-yes}" == no ]]; then return 1; fi
    printf '/ipfs/oldCID\n'
  }
  explorer_action_ask() {
    printf '%s\n' "$1" > "$work/prompt"
    DUAL_PANEL_BATCH_ANSWER="$answer"
    return 0
  }
  dual_rpc_stat() { printf 'newCID 3\n'; }
  api_json() {
    printf '%s\n' "$1" >> "$work/publish"
    printf '{"Name":"key123","Value":"/ipfs/newCID"}\n'
  }
  answer=n
  explorer_publish /left/note.txt 0 newCID
  grep -q 'Current target: /ipfs/oldCID' "$work/prompt"
  [[ ! -e "$work/publish" ]]
  if resolve_ok=no explorer_publish /left/note.txt 0 newCID; then exit 1; fi
  [[ ! -e "$work/publish" ]]
  answer=y
  explorer_publish /left/note.txt 0 newCID | grep -q 'Published to IPNS'
  grep -qx 'name/publish?arg=/ipfs/newCID&key=key123&ipns-base=base36' "$work/publish"
)

printf 'OK: gateway profiles, MFS transfer guards and modes, and IPNS confirmation.\n'
