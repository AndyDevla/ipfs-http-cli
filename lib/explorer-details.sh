#!/bin/bash

explorer_mfs_details() {
  local path="$1" reply cid pin
  reply=$(api_json "files/stat?arg=$(urlencode "$path")") || return 1
  cid=$(jq -er '.Hash | strings | select(test("^[a-zA-Z0-9]+$"))' <<< "$reply") || return 1
  printf 'Path: %q\n' "$path"
  jq -r '"CID: \(.Hash)\nType: \(.Type)\nSize: \(.Size) bytes\nDAG size: \(.CumulativeSize // 0) bytes"' <<< "$reply" || return 1
  if pin=$(api_json "pin/ls?arg=$cid" 2>&1); then
    pin=$(jq -r --arg cid "$cid" '.Keys[$cid].Type // "No pin returned"' <<< "$pin") || return 1
    case "$pin" in direct|recursive|indirect|'No pin returned') printf 'Pin: %s\n' "$pin" ;;
      *) printf 'Pin: unknown\n' ;; esac
  elif [[ "$pin" == *'not pinned'* ]]; then
    printf 'Pin: not pinned\n'
  else
    printf 'Pin: could not verify\n'
  fi
}

explorer_local_details() {
  local path="$1"
  [[ -f "$path" || -d "$path" ]] && [[ ! -L "$path" ]] || return 1
  printf 'Path: %q\n' "$path"
  stat -c $'Type: %F\nSize on this entry: %s bytes\nPermissions: %A\nModified: %y' -- "$path"
}

explorer_preview() (
  local backend="$1" path="$2" sample
  command -v python3 >/dev/null ||
    { printf '[ERROR] Text preview requires Python 3.\n' >&2; return 1; }
  sample=$(mktemp "${TMPDIR:-/tmp}/ipfs-preview.XXXXXXXX") || return 1
  trap 'rm -f -- "$sample"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  if [[ "$backend" == mfs ]]; then
    rpc_request "files/read?arg=$(urlencode "$path")&count=8193" "$sample" --max-filesize 65536 || return 1
  elif [[ ! -f "$path" || -L "$path" ]] || ! head -c 8193 -- "$path" > "$sample"; then
    printf '[ERROR] Could not read a regular Local file.\n' >&2
    return 1
  fi
  python3 - "$sample" <<'PY'
from pathlib import Path
import sys
import unicodedata

with Path(sys.argv[1]).open("rb") as sample:
    data = sample.read(8193)
clipped = len(data) > 8192
try:
    content = data[:8192].decode("utf-8")
except UnicodeDecodeError as exc:
    if not clipped or exc.reason != "unexpected end of data":
        sys.exit("[ERROR] This preview supports UTF-8 text only.")
    content = data[:exc.start].decode("utf-8")
if "\x00" in content:
    sys.exit("[ERROR] This appears to be a binary file.")
content = content.replace("\r\n", "\n")
print("".join(
    char if char in "\n\t" or unicodedata.category(char) not in {"Cc", "Cf"}
    else repr(char)[1:-1]
    for char in content
))
if clipped:
    print("\n[INFO] Preview limited to the first 8 KiB.")
PY
)

explorer_clipboard() {
  local text="$1"
  if [[ -n "${WAYLAND_DISPLAY:-}" ]] && command -v wl-copy >/dev/null &&
     printf '%s' "$text" | wl-copy >/dev/null 2>&1; then return 0; fi
  if [[ -n "${DISPLAY:-}" ]] && command -v xclip >/dev/null &&
     printf '%s' "$text" | xclip -selection clipboard >/dev/null 2>&1; then return 0; fi
  if command -v pbcopy >/dev/null &&
     printf '%s' "$text" | pbcopy >/dev/null 2>&1; then return 0; fi
  return 1
}

explorer_copy_cid() {
  local path="$1" kind="$2" reply cid
  reply=$(dual_rpc_stat "$path" "$kind") || return 1
  cid="${reply%% *}"
  explorer_clipboard "$cid" && return 0
  UI_RESULT_NESTED=1 ui_show_result 'CID (copy manually)' printf '%s\n' "$cid"
  return 3
}
