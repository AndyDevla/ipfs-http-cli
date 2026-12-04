#!/bin/bash

TRANSFER_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Escape both levels: curl's -F file syntax and its config file syntax.
rpc_form_line() {
  local path="$1" name="$2" type="$3" form
  name=$(urlencode "$name")
  if [[ "$type" == directory ]]; then
    form="file=;type=application/x-directory;filename=$name"
  else
    path="${path//\\/\\\\}"
    path="${path//\"/\\\"}"
    form="file=@\"$path\";type=application/octet-stream;filename=$name"
  fi
  rpc_config_line form "$form"
}

rpc_add_path() (
  local source="$1" type="$2" options="$3" work path
  local rpc_deadline="${IPFS_HTTP_TRANSFER_TIMEOUT:-3600}"
  work=$(mktemp -d "${TMPDIR:-/tmp}/ipfs-http-upload.XXXXXXXX") || return 1
  trap 'rm -rf -- "$work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  if [[ "$type" == 1 ]]; then
    # Kubo expects an uninterrupted traversal of each directory's subtree.
    find "$source" -print0 > "$work/paths" || return 1
  else
    printf '%s\0' "$source" > "$work/paths"
  fi
  while IFS= read -r -d '' path; do
    if [[ ! -L "$path" && -d "$path" ]]; then
      rpc_form_line "$path" "${path#"${source%/*}/"}" directory || return 1
    elif [[ ! -L "$path" && -f "$path" ]]; then
      rpc_form_line "$path" "${path#"${source%/*}/"}" file || return 1
    else
      printf '[ERROR] The source contains a link, special file, or unavailable entry.\n' >&2
      return 1
    fi
  done < "$work/paths" > "$work/form"
  [[ -s "$work/form" ]] || return 1

  # Use a config file for multipart arguments so large trees do not hit ARG_MAX.
  rpc_request "add?quieter=true&progress=false&empty-dirs=true&$options" \
    "$work/response" --config "$work/form" || return 1
  jq -ers --arg root "${source##*/}" --argjson wrapped "$([[ "$options" == *wrap-with-directory=true* ]] && echo true || echo false)" '
    select(length > 0 and all(.[]; type == "object" and (has("Message") | not)))
    | last | select(.Name == $root or ($ARGS.named.wrapped and .Name == ""))
    | .Hash | select(type == "string" and test("^[A-Za-z0-9]+$"))
  ' "$work/response"
)

# With no explicit destination, preserve the archive root name in the selected directory.
rpc_download_to() (
  local path="$1" dest="$2" root="${3:-}" type="${4:-auto}" rpc_total="${5:-0}"
  local parent="${6:-}" stage extracted
  local rpc_deadline="${IPFS_HTTP_TRANSFER_TIMEOUT:-3600}"
  command -v python3 >/dev/null || {
    printf '[ERROR] Downloads require Python 3 to validate and extract the archive.\n' >&2
    return 1
  }
  if [[ -n "$dest" ]]; then
    parent="${dest%/*}"
    [[ -n "$parent" ]] || parent=/
    if [[ -e "$dest" || -L "$dest" ]]; then
      printf '[ERROR] The destination already exists.\n' >&2
      return 1
    fi
  fi
  stage=$(mktemp -d "$parent/.ipfs-download.XXXXXXXX") || return 1
  trap 'rm -rf -- "$stage"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  rpc_request "get?arg=$(urlencode "$path")&archive=false&compress=false&progress=false" \
    "$stage/content.tar" || return 1
  if [[ -n "${rpc_progress:-}" ]]; then
    printf 'Extracting and checking download...\n' > "$DUAL_PANEL_TRANSFER_PROGRESS_FILE"
  fi
  mkdir -- "$stage/extracted" || return 1
  python3 "$TRANSFER_LIB_DIR/extract-unixfs.py" "$stage/content.tar" \
    "$stage/extracted" "$root" "$type" "$rpc_total" > "$stage/root" || return 1
  IFS= read -r -d '' extracted < "$stage/root" || return 1
  [[ -n "$dest" ]] || dest="${parent%/}/$extracted"
  mv -T -n -- "$stage/extracted/$extracted" "$dest" || return 1
  if [[ -e "$stage/extracted/$extracted" || -L "$stage/extracted/$extracted" ]]; then
    printf '[ERROR] Destination exists; it was not replaced.\n' >&2
    return 1
  fi
  printf '[OK] Saved to: %q\n' "$dest"
)

rpc_export_car() (
  local cid="$1" dest="$2" parent=. stage
  local rpc_deadline="${IPFS_HTTP_TRANSFER_TIMEOUT:-3600}"
  [[ -n "$dest" ]] || return 1
  if [[ "$dest" == */* ]]; then parent="${dest%/*}"; parent="${parent:-/}"; fi
  stage=$(mktemp -- "$parent/.ipfs-car.XXXXXXXX") || return 1
  trap 'rm -f -- "$stage"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  local rpc_media_type=application/vnd.ipld.car
  rpc_request "dag/export?arg=$(urlencode "$cid")" "$stage" || return 1
  if [[ ! -s "$stage" ]]; then
    printf '[ERROR] Kubo returned an empty CAR.\n' >&2
    return 1
  fi
  mv -T -n -- "$stage" "$dest" || return 1
  if [[ -e "$stage" ]]; then
    printf '[ERROR] Destination exists; it was not replaced.\n' >&2
    return 1
  fi
  printf '[OK] Exported to: %q\n' "$dest"
)

rpc_import_car() (
  local path="$1" reply rpc_deadline="${IPFS_HTTP_TRANSFER_TIMEOUT:-3600}"
  [[ -f "$path" && -r "$path" ]] || { printf '[ERROR] Choose a readable CAR file.\n' >&2; return 1; }
  # Quote the file path for curl's multipart grammar.
  path="${path//\\/\\\\}"
  path="${path//\"/\\\"}"
  reply=$(api_json 'dag/import' --form "file=@\"$path\"") || return 1
  if jq -es 'any(.[]; .Root.PinErrorMsg? // "" | length > 0)' <<< "$reply" >/dev/null; then
    printf '[ERROR] Kubo imported blocks but could not pin one or more roots.\n' >&2
    jq . <<< "$reply"
    return 1
  fi
  jq . <<< "$reply"
)
