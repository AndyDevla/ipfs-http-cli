#!/bin/bash

dual_rpc_list() {
  local listing
  listing=$(api_json "files/ls?arg=$(urlencode "$1")&long=true") || return 1
  jq -esc '
    def integer: type == "number" and . >= 0 and floor == .;
    def entry:
      (.Name | type == "string" and length > 0 and . != "." and . != ".."
        and (contains("/") | not) and (explode | index(0) == null))
      and (.Type | integer and . != 3)
      and ((.Size // 0) | integer);
    select(length == 1) | .[0]
    | select(type == "object" and has("Entries") and (has("Message") | not))
    | if .Entries == null then .Entries = [] else . end
    | select(.Entries | type == "array" and all(.[]; entry))
  ' <<< "$listing"
}

dual_rpc_stat() {
  local response expected="${2:-}"
  case "$expected" in 0) expected=file ;; 1) expected=directory ;; esac
  response=$(api_json "files/stat?arg=$(urlencode "$1")") || return 1
  jq -ers --arg expected "$expected" '
    select(length == 1) | .[0]
    | select((.Type == "file" or .Type == "directory") and ($expected == "" or .Type == $expected)
      and (.Hash | type == "string" and test("^[A-Za-z0-9]+$"))
      and (.Size | type == "number" and . >= 0 and . <= 9007199254740991 and floor == .))
    | if $expected == "" then "\(.Hash) \(.Size) \(.Type)" else "\(.Hash) \(.Size)" end
  ' <<< "$response"
}

dual_rpc_copy() {
  local cid="$1" dest="$2" type="$3" saved
  rpc_mutate "files/cp?arg=/ipfs/$cid&arg=$(urlencode "$dest")&force=false" || return 1
  saved=$(dual_rpc_stat "$dest" "$type") || return 1
  [[ "${saved%% *}" == "$cid" ]]
}

dual_rpc_remove() {
  local recursive=false
  [[ "$1" == /* && "$1" != / ]] || return 1
  [[ "$2" != 1 ]] || recursive=true
  rpc_mutate "files/rm?arg=$(urlencode "$1")&recursive=$recursive"
}

dual_rpc_mkdir() {
  rpc_mutate "files/mkdir?arg=$(urlencode "$1")&parents=false"
}

# Rename/move an MFS reference without the overwrite behavior of files/mv.
dual_rpc_move() {
  dual_rpc_transfer mv "$@"
}

# An MFS transfer links existing blocks. Return 2 when a move created its
# destination but could not confirm removal of the original.
dual_rpc_transfer() {
  local action="$1" source="$2" destination="$3" expected="${4:-}"
  local original current cid size kind type=0
  [[ "$action" == cp || "$action" == mv ]] || return 1
  [[ "$destination" != */ ]] || destination+="${source##*/}"
  if [[ "$source" != /* || "$source" == / || "$destination" != /* ||
        "$destination" == / || "$destination" == "$source" || "$destination" == "$source/"* ]] ||
     [[ "$destination/" == *//* || "$destination/" == */./* || "$destination/" == */../* ||
        "$source/" == *//* || "$source/" == */./* || "$source/" == */../* ]]; then
    printf '[ERROR] Choose a different MFS destination outside the source.\n' >&2
    return 1
  fi
  original=$(dual_rpc_stat "$source") || return 1
  read -r cid size kind <<< "$original"
  [[ "$kind" != directory ]] || type=1
  if [[ -n "$expected" && "$type" != "$expected" ]]; then
    printf '[ERROR] The MFS source changed type.\n' >&2
    return 1
  fi
  if ! dual_rpc_copy "$cid" "$destination" "$type"; then
    printf '[ERROR] Could not verify the destination. No source removal was attempted.\n' >&2
    return 1
  fi
  [[ "$action" != cp ]] || return 0
  if ! current=$(dual_rpc_stat "$source") || [[ "$original" != "$current" ]]; then
    printf '[ERROR] Destination created. Source changed or could not be verified.\n' >&2
    return 2
  fi
  if ! dual_rpc_remove "$source" "$type"; then
    printf '[ERROR] Destination created. Could not confirm source removal.\n' >&2
    return 2
  fi
}

dual_local_fingerprint() (
  set -o pipefail
  LC_ALL=C find "$1" -printf '%p\0%y\0%D\0%i\0%s\0%T@\0%C@\0' | sha256sum
)

dual_rpc_add() {
  local rpc_action="$3" rpc_progress=''
  if [[ "$2" == 0 && -n "${DUAL_PANEL_TRANSFER_PROGRESS_FILE:-}" ]]; then rpc_progress=upload; fi
  rpc_add_path "$1" "$2" 'pin=false'
}

dual_rpc_download() {
  local rpc_action="$5" rpc_progress=''
  if [[ "$3" == 0 && -n "${DUAL_PANEL_TRANSFER_PROGRESS_FILE:-}" ]]; then rpc_progress=download; fi
  rpc_download_to "/ipfs/$1" "$2" "$1" "$3" "$4" >/dev/null
}
