#!/bin/bash

# Local/MFS explorer adapted from IPFS HTTP CLI CLI.
_dual_panel_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_dual_panel_lib/dual-pane-rpc.sh"
source "$_dual_panel_lib/dual-pane-batch.sh"
unset _dual_panel_lib

dual_panel_read_key() {
  ui_read_key "${1:-1}" || return "$?"
  MFS_KEY="$UI_KEY"
}

# Local provider for the dual-pane view. Symlinks are visible but deliberately
# not traversable, preventing directory cycles and keeping navigation local.
dual_local_list() (
  local dir="$1" base path name type size
  local i offset size_index=0
  local -a names=() types=() stat_paths=() stat_sizes=()
  local -a chunk=() chunk_sizes=()
  [[ -d "$dir" && ! -L "$dir" && -r "$dir" && -x "$dir" ]] || return 1
  shopt -s nullglob dotglob
  base="${dir%/}"
  [[ -n "$base" ]] || base=/
  for path in "$base"/*; do
    name="${path##*/}"
    if [[ -L "$path" ]]; then
      type=2; size=0
    elif [[ -d "$path" ]]; then
      type=1; size=0
    elif [[ -f "$path" ]]; then
      type=0; size=0
      stat_paths+=("$path")
    else
      continue
    fi
    names+=("$name"); types+=("$type")
  done
  for ((offset=0; offset<${#stat_paths[@]}; offset+=512)); do
    chunk=("${stat_paths[@]:offset:512}")
    mapfile -t chunk_sizes < <(stat -c '%s' -- "${chunk[@]}" 2>/dev/null)
    (( ${#chunk_sizes[@]} == ${#chunk[@]} )) || return 1
    stat_sizes+=("${chunk_sizes[@]}")
  done
  {
    for i in "${!names[@]}"; do
      if [[ "${types[$i]}" == 0 ]]; then
        size="${stat_sizes[$size_index]}"
        size_index=$((size_index+1))
      else
        size=0
      fi
      printf '%s\0%s\0%s\0' "${names[$i]}" "${types[$i]}" "$size"
    done
  } | jq -Rs '
    split("\u0000") as $fields
    | [range(0; (($fields | length) - 1) / 3) as $i
       | {Name:$fields[$i * 3],
          Type:($fields[$i * 3 + 1] | tonumber),
          Size:($fields[$i * 3 + 2] | tonumber)}]
    | {Entries:sort_by(.Type != 1, .Name)}
  '
)

dual_panel_default_local_dir() {
  local candidate
  if [[ -n "${HOME:-}" && -d "$HOME" && -r "$HOME" && -x "$HOME" ]]; then
    (cd -- "$HOME" 2>/dev/null && pwd -P) && return 0
  fi
  candidate="${PWD:-}"
  if [[ -n "$candidate" && -d "$candidate" && -r "$candidate" && -x "$candidate" ]]; then
    (cd -- "$candidate" 2>/dev/null && pwd -P) && return 0
  fi
  printf '/'
}

dual_panel_resolve_local_dir() {
  local requested="${1:-}"
  if [[ -n "$requested" && -d "$requested" && -r "$requested" && -x "$requested" ]]; then
    (cd -- "$requested" 2>/dev/null && pwd -P) && return 0
  fi
  dual_panel_default_local_dir
}

# Assign directly so command substitution cannot strip a filename's final newline.
dual_panel_child_path() {
  printf -v "$1" '%s/%s' "${2%/}" "$3"
}

# Slot names stay constant; only the left slot changes its provider.
dual_panel_is_local() {
  [[ "$1" == local && "${DUAL_PANEL_MODE:-local}" != mfs ]]
}

dual_panel_provider() {
  if dual_panel_is_local "$1"; then printf 'local'; else printf 'mfs'; fi
}

dual_panel_label() {
  if [[ "${DUAL_PANEL_MODE:-local}" == mfs ]]; then
    if [[ "$1" == local ]]; then printf 'MFS LEFT'; else printf 'MFS RIGHT'; fi
  elif [[ "$1" == local ]]; then printf 'LOCAL'
  else printf 'MFS'; fi
}

dual_panel_switch_mode() {
  if [[ "$DUAL_PANEL_MODE" == local ]]; then
    local_mode_paths=("$local_dir" "$mfs_dir")
    if [[ "${#mfs_mode_paths[@]}" == 0 ]]; then mfs_mode_paths=("$mfs_dir" "$mfs_dir"); fi
    local_dir="${mfs_mode_paths[0]}"; mfs_dir="${mfs_mode_paths[1]}"
    DUAL_PANEL_MODE=mfs
  else
    mfs_mode_paths=("$local_dir" "$mfs_dir")
    local_dir="${local_mode_paths[0]}"; mfs_dir="${local_mode_paths[1]}"
    DUAL_PANEL_MODE=local
  fi
}

dual_panel_valid_name() {
  [[ -n "$1" && "$1" != . && "$1" != .. && "$1" != */* &&
        "$1" != *[[:cntrl:]]* ]]
}

dual_panel_create_folder() {
  local backend="$1" dir="$2" new_name="$3" destination
  if ! dual_panel_valid_name "$new_name"; then
    message='Enter a single folder name without slashes or control characters.'
    return 1
  fi
  dual_panel_child_path destination "$dir" "$new_name"
  if [[ "$backend" == local ]]; then
    if [[ -e "$destination" || -L "$destination" ]]; then
      message='That name already exists in Local.'
      return 1
    fi
    if [[ ! -d "$dir" || -L "$dir" ]] || ! mkdir -- "$destination" 2>/dev/null; then
      message='Could not create the Local folder. Check the name and permissions.'
      return 1
    fi
  elif ! dual_rpc_mkdir "$destination" 2>/dev/null; then
    message='Could not confirm folder creation in MFS. Check the listing before retrying.'
    return 1
  fi
  printf -v message 'Created %q in %s.' "$new_name" "$backend"
}

dual_panel_rename_entry() {
  local backend="$1" dir="$2" old_name="$3" type="$4" new_name="$5"
  local source destination original current
  if [[ -z "$old_name" || "$old_name" == . || "$old_name" == .. || "$old_name" == */* ||
        ( "$type" != 0 && "$type" != 1 ) ]]; then
    message='Select a file or folder to rename.'
    return 1
  fi
  if ! dual_panel_valid_name "$new_name"; then
    message='Enter a single new name without slashes or control characters.'
    return 1
  fi
  if [[ "$old_name" == "$new_name" ]]; then
    message='The name is already the same.'
    return 1
  fi
  dual_panel_child_path source "$dir" "$old_name"
  dual_panel_child_path destination "$dir" "$new_name"
  if [[ "$backend" == local ]]; then
    if [[ ! -d "$dir" || -L "$dir" || -L "$source" ||
          ( "$type" == 0 && ! -f "$source" ) || ( "$type" == 1 && ! -d "$source" ) ]]; then
      message='The Local entry is unavailable or changed type.'
      return 1
    fi
    if [[ -e "$destination" || -L "$destination" ]]; then
      message='That name already exists in Local.'
      return 1
    fi
    if ! mv -T -n -- "$source" "$destination" 2>/dev/null ||
       [[ -e "$source" || -L "$source" ]]; then
      message='Could not rename the Local entry. Check the destination and permissions.'
      return 1
    fi
  else
    if ! original=$(dual_rpc_stat "$source" "$type" 2>/dev/null); then
      message='The MFS entry is unavailable or changed type.'
      return 1
    fi
    # files/mv can replace an existing file. Copy without force, verify the
    # new reference, and check the original again before removing it.
    if ! dual_rpc_copy "${original%% *}" "$destination" "$type" 2>/dev/null; then
      message='Could not confirm the new MFS name. Check for a conflict; the original was kept.'
      return 1
    fi
    if ! current=$(dual_rpc_stat "$source" "$type" 2>/dev/null) || [[ "$original" != "$current" ]]; then
      message='New name created in MFS; the original changed or could not be verified and was kept.'
      return 1
    fi
    if ! dual_rpc_remove "$source" "$type" 2>/dev/null; then
      message='New name created in MFS; could not confirm removal of the original.'
      return 1
    fi
  fi
  printf -v message 'Renamed %q to %q.' "$old_name" "$new_name"
}

dual_panel_delete_entry() {
  local backend="$1" name="$2" type="$3"
  local local_dir="$4" mfs_dir="$5" recursive_confirmed="${6:-false}"
  local target listing expected_type status=0

  if [[ "$backend" == local && "${DUAL_PANEL_MODE:-local}" == mfs ]]; then
    backend=mfs
    mfs_dir="$local_dir"
  fi
  DUAL_PANEL_DELETE_MESSAGE=''
  DUAL_PANEL_DELETE_CHANGED=false
  [[ "$backend" == local || "$backend" == mfs ]] || {
    DUAL_PANEL_DELETE_MESSAGE='Unknown panel; nothing was deleted.'
    return 1
  }
  [[ -n "$name" && "$name" != . && "$name" != .. && "$name" != */* ]] || {
    DUAL_PANEL_DELETE_MESSAGE='The root, parent row, and invalid names cannot be deleted.'
    return 1
  }
  [[ "$type" == 0 || "$type" == 1 || ( "$backend" == local && "$type" == 2 ) ]] || {
    DUAL_PANEL_DELETE_MESSAGE='The selected entry type cannot be deleted.'
    return 1
  }
  if [[ "$type" == 1 && "$recursive_confirmed" != true ]]; then
    DUAL_PANEL_DELETE_MESSAGE='Directory deletion requires explicit recursive confirmation.'
    return 1
  fi

  if [[ "$backend" == local ]]; then
    dual_panel_child_path target "$local_dir" "$name"
    [[ "$target" != / && -d "$local_dir" && ! -L "$local_dir" ]] || {
      DUAL_PANEL_DELETE_MESSAGE='The Local parent is unavailable or unsafe; nothing was deleted.'
      return 1
    }
    case "$type" in
      0)
        [[ -f "$target" && ! -L "$target" ]] || {
          DUAL_PANEL_DELETE_MESSAGE='The selected Local file is no longer available or changed type.'
          return 1
        }
        rm -- "$target" || status=$?
        ;;
      1)
        [[ -d "$target" && ! -L "$target" ]] || {
          DUAL_PANEL_DELETE_MESSAGE='The selected Local directory is no longer available or changed type.'
          return 1
        }
        rm -r -- "$target" || status=$?
        ;;
      2)
        [[ -L "$target" ]] || {
          DUAL_PANEL_DELETE_MESSAGE='The selected Local symlink is no longer available or changed type.'
          return 1
        }
        # rm removes the link itself; it never traverses its target.
        rm -- "$target" || status=$?
        ;;
    esac
    if (( status != 0 )); then
      DUAL_PANEL_DELETE_MESSAGE='Could not delete the Local entry.'
      return "$status"
    fi
    DUAL_PANEL_DELETE_CHANGED=true
    printf -v DUAL_PANEL_DELETE_MESSAGE 'Deleted %q from Local.' "$name"
    return 0
  fi

  [[ "$mfs_dir" == /* ]] || {
    DUAL_PANEL_DELETE_MESSAGE='The MFS parent path is invalid; nothing was deleted.'
    return 1
  }
  case "$mfs_dir" in
    *//*|*/./*|*/.|*/../*|*/..)
      DUAL_PANEL_DELETE_MESSAGE='The MFS parent path is invalid; nothing was deleted.'
      return 1
      ;;
  esac
  dual_panel_child_path target "$mfs_dir" "$name"
  [[ "$target" != / ]] || {
    DUAL_PANEL_DELETE_MESSAGE='The MFS root cannot be deleted.'
    return 1
  }
  listing=$(dual_rpc_list "$mfs_dir") || {
    DUAL_PANEL_DELETE_MESSAGE='Could not verify the MFS entry; nothing was deleted.'
    return 1
  }
  expected_type="$type"
  if ! jq -e --arg name "$name" --argjson type "$expected_type" \
    'any(.Entries[]?; .Name == $name and .Type == $type)' \
    <<< "$listing" >/dev/null; then
    DUAL_PANEL_DELETE_MESSAGE='The selected MFS entry is no longer available or changed type.'
    return 1
  fi
  dual_rpc_remove "$target" "$type" || status=$?
  if (( status != 0 )); then
    DUAL_PANEL_DELETE_MESSAGE='Could not remove the MFS entry.'
    return "$status"
  fi
  DUAL_PANEL_DELETE_CHANGED=true
  printf -v DUAL_PANEL_DELETE_MESSAGE 'Removed %q from MFS; this does not immediately free space or run garbage collection.' "$name"
}

dual_panel_transfer_progress_write() {
  local action="$1" bytes="${2:-0}" total="${3:-0}" phase="${4:-copy}"
  local idle="${5:-0}" label status percent=0 human human_total
  [[ -n "${DUAL_PANEL_TRANSFER_PROGRESS_FILE:-}" ]] || return 0
  [[ "$action" == mv ]] && label=MOVE || label=COPY
  if [[ "$phase" == remove ]]; then
    status='Removing source...'
  elif [[ "$total" =~ ^[0-9]+$ ]] && (( total > 0 )) &&
       [[ "$bytes" =~ ^[0-9]+$ ]]; then
    percent=$((bytes * 100 / total))
    (( percent < 100 )) || percent=99
    status="$label $percent%"
  elif [[ "$bytes" =~ ^[0-9]+$ ]] && (( bytes > 0 )); then
    dual_panel_human_size human "$bytes"
    status="$label $human"
  else
    status="$label..."
  fi
  if [[ "$phase" == download ]]; then
    dual_panel_human_size human "$bytes"
    if [[ "$total" =~ ^[0-9]+$ ]] && (( total > 0 )); then
      dual_panel_human_size human_total "$total"
      status+=" ($human/$human_total)"
    else
      status="$label $human"
    fi
    if [[ "$idle" =~ ^[0-9]+$ ]] && (( idle >= 30 )); then
      if [[ "$total" =~ ^[0-9]+$ ]] && (( total > 0 )); then
        status="$label $percent% | No advance: ${idle}s ($human/$human_total)"
      else
        status+=" | No advance: ${idle}s"
      fi
    fi
  fi
  printf '%s\n' "$status" > "$DUAL_PANEL_TRANSFER_PROGRESS_FILE"
}

dual_panel_transfer_progress_percent() {
  local action="$1" value="$2" label percent
  [[ -n "${DUAL_PANEL_TRANSFER_PROGRESS_FILE:-}" ]] || return 0
  [[ "$action" == mv ]] && label=MOVE || label=COPY
  percent="${value%%.*}"
  [[ "$percent" =~ ^[0-9]+$ ]] || return 0
  (( percent >= 0 )) || percent=0
  (( percent < 100 )) || percent=99
  printf '%s %s%%\n' "$label" "$percent" > "$DUAL_PANEL_TRANSFER_PROGRESS_FILE"
}

dual_panel_transfer_entry() {
  local action="$1" source_backend="$2" name="$3" type="$4"
  local local_dir="$5" mfs_dir="$6"
  local source destination cid listing status=0 source_state current_state details total_bytes

  DUAL_PANEL_TRANSFER_MESSAGE=''
  DUAL_PANEL_TRANSFER_CHANGED=false
  [[ "$action" == cp || "$action" == mv ]] || {
    DUAL_PANEL_TRANSFER_MESSAGE='Unsupported transfer action.'
    return 1
  }
  [[ "$type" == 0 || "$type" == 1 ]] || {
    DUAL_PANEL_TRANSFER_MESSAGE='Parent rows and symbolic links cannot be transferred.'
    return 1
  }

  if [[ -z "$name" || "$name" == . || "$name" == .. || "$name" == */* ]]; then
    DUAL_PANEL_TRANSFER_MESSAGE='Invalid entry name.'
    return 1
  fi
  if [[ "${DUAL_PANEL_MODE:-local}" == mfs ]]; then
    if [[ "$source_backend" == local ]]; then
      dual_panel_child_path source "$local_dir" "$name"
      dual_panel_child_path destination "$mfs_dir" "$name"
    else
      dual_panel_child_path source "$mfs_dir" "$name"
      dual_panel_child_path destination "$local_dir" "$name"
    fi
    dual_rpc_transfer "$action" "$source" "$destination" "$type" || status=$?
    case "$status" in
      0)
        DUAL_PANEL_TRANSFER_CHANGED=true
        if [[ "$action" == mv ]]; then
          printf -v DUAL_PANEL_TRANSFER_MESSAGE 'Moved %q to %q.' "$source" "$destination"
        else
          printf -v DUAL_PANEL_TRANSFER_MESSAGE 'Copied %q to %q.' "$source" "$destination"
        fi ;;
      2)
        DUAL_PANEL_TRANSFER_CHANGED=true
        DUAL_PANEL_TRANSFER_MESSAGE='MFS destination created; source removal could not be confirmed.' ;;
      *) DUAL_PANEL_TRANSFER_MESSAGE='MFS transfer failed. Check the destination and source.' ;;
    esac
    return "$status"
  fi
  if [[ ! -d "$local_dir" || -L "$local_dir" ]]; then
    DUAL_PANEL_TRANSFER_MESSAGE='The Local directory is unavailable or unsafe.'
    return 1
  fi

  if [[ "$source_backend" == local ]]; then
    dual_panel_child_path source "$local_dir" "$name"
    dual_panel_child_path destination "$mfs_dir" "$name"
    if [[ -L "$source" || ( "$type" == 1 && ! -d "$source" ) ||
          ( "$type" == 0 && ! -f "$source" ) ]]; then
      DUAL_PANEL_TRANSFER_MESSAGE='The selected local entry is no longer available or changed type.'
      return 1
    fi
    listing=$(dual_rpc_list "$mfs_dir") || {
      DUAL_PANEL_TRANSFER_MESSAGE='Could not verify the MFS destination; nothing was copied.'
      return 1
    }
    if jq -e --arg name "$name" 'any(.Entries[]?; .Name == $name)' \
      <<< "$listing" >/dev/null; then
      DUAL_PANEL_TRANSFER_MESSAGE='The MFS destination already exists; nothing was overwritten.'
      return 1
    fi

    if [[ "$action" == mv ]]; then
      source_state=$(dual_local_fingerprint "$source") || {
        DUAL_PANEL_TRANSFER_MESSAGE='Could not verify the Local original.'
        return 1
      }
    fi
    if ! cid=$(dual_rpc_add "$source" "$type" "$action"); then
      DUAL_PANEL_TRANSFER_MESSAGE='Could not import the Local entry into IPFS.'
      return 1
    fi
    if ! dual_rpc_copy "$cid" "$destination" "$type"; then
      DUAL_PANEL_TRANSFER_MESSAGE='Could not confirm the MFS copy; the Local original was kept.'
      return 1
    fi
    DUAL_PANEL_TRANSFER_CHANGED=true
    if [[ "$action" == mv ]]; then
      dual_panel_transfer_progress_write "$action" 0 0 remove
      if ! current_state=$(dual_local_fingerprint "$source") || [[ "$source_state" != "$current_state" ]]; then
        DUAL_PANEL_TRANSFER_MESSAGE='Copied to MFS; the Local original changed and was kept.'
        return 2
      fi
      if [[ "$type" == 1 ]]; then rm -r -- "$source" 2>/dev/null || status=$?
      else rm -- "$source" 2>/dev/null || status=$?; fi
      if (( status != 0 )); then
        DUAL_PANEL_TRANSFER_MESSAGE='Copied to MFS, but could not remove the local original.'
        return 2
      fi
    fi
    printf -v DUAL_PANEL_TRANSFER_MESSAGE 'Copied %q from Local to MFS.' "$name"
    [[ "$action" != mv ]] || printf -v DUAL_PANEL_TRANSFER_MESSAGE 'Moved %q from Local to MFS.' "$name"
    return 0
  fi

  if [[ "$source_backend" != mfs ]]; then
    DUAL_PANEL_TRANSFER_MESSAGE='Unknown source panel.'
    return 1
  fi
  dual_panel_child_path source "$mfs_dir" "$name"
  dual_panel_child_path destination "$local_dir" "$name"
  if [[ -e "$destination" || -L "$destination" ]]; then
    DUAL_PANEL_TRANSFER_MESSAGE='The local destination already exists; nothing was overwritten.'
    return 1
  fi
  if ! details=$(dual_rpc_stat "$source" "$type"); then
    DUAL_PANEL_TRANSFER_MESSAGE='Could not read the selected MFS entry.'
    return 1
  fi
  read -r cid total_bytes <<< "$details"
  if ! dual_rpc_download "$cid" "$destination" "$type" "$total_bytes" "$action"; then
    DUAL_PANEL_TRANSFER_MESSAGE='Could not copy the MFS entry locally; the MFS original was kept.'
    return 1
  fi
  DUAL_PANEL_TRANSFER_CHANGED=true
  if [[ "$action" == mv ]]; then
    dual_panel_transfer_progress_write "$action" 0 0 remove
    if ! current_state=$(dual_rpc_stat "$source" "$type") || [[ "$details" != "$current_state" ]]; then
      DUAL_PANEL_TRANSFER_MESSAGE='Copied locally; the MFS original changed or could not be verified and was kept.'
      return 2
    fi
    dual_rpc_remove "$source" "$type" || status=$?
    if (( status != 0 )); then
      DUAL_PANEL_TRANSFER_MESSAGE='Copied locally, but could not remove the MFS original.'
      return 2
    fi
  fi
  printf -v DUAL_PANEL_TRANSFER_MESSAGE 'Copied %q from MFS to Local.' "$name"
  [[ "$action" != mv ]] || printf -v DUAL_PANEL_TRANSFER_MESSAGE 'Moved %q from MFS to Local.' "$name"
}

dual_panel_project_listing() {
  local listing_file="$1" rows_file="$2" sort_key="$3" sort_order="$4"
  jq -e -r -j --arg sort_key "$sort_key" --arg sort_order "$sort_order" '
    def valid_entry:
      (.Name | type == "string" and length > 0
        and (contains("/") | not) and (explode | index(0) == null))
      and (.Type | type == "number")
      and ((.Size // 0) | type == "number");
    if type != "object" or (has("Entries") | not) then
      error("invalid listing")
    elif .Entries != null and
      (.Entries | type != "array" or (all(.[]; valid_entry) | not)) then
      error("invalid entries")
    else
      [.Entries[]? | select(.Name != "." and .Name != "..")] as $entries
      | ($entries | length | tostring), "\u0000",
        (
          (if $sort_key == "name" then
             ($entries | sort_by([(.Name | ascii_downcase), .Name, .Type])
               | if $sort_order == "desc" then reverse else . end)
           elif $sort_key == "type" then
             ($entries | sort_by([
               (if .Type == 1 then (if $sort_order == "desc" then 2 else 0 end)
                elif .Type == 0 then 1
                else (if $sort_order == "desc" then 0 else 2 end) end),
               (.Name | ascii_downcase), .Name]))
           elif $sort_key == "size" then
             ($entries | sort_by([
               (if .Type == 0 then 0 else 1 end),
               (if .Type == 0 then
                 (if $sort_order == "desc" then -(.Size // 0) else (.Size // 0) end)
                else 0 end),
               (.Name | ascii_downcase), .Name]))
           else $entries end)[]
          | .Name, "\u0000", (.Type | tostring), "\u0000",
            ((.Size // 0) | tostring), "\u0000"
        )
    end
  ' < "$listing_file" > "$rows_file" 2>/dev/null
}

dual_panel_human_size() {
  local output_name="$1" bytes="${2:-0}" length unit integer_digits whole tenths hundredths
  local -a units=(B KB MB GB TB PB EB)
  local -n output_ref="$output_name"
  [[ "$bytes" =~ ^[0-9]+$ ]] || bytes=0
  while [[ ${#bytes} -gt 1 && "$bytes" == 0* ]]; do bytes="${bytes#0}"; done
  length=${#bytes}
  if (( length <= 3 )); then
    output_ref="$bytes B"
    return
  fi
  unit=$(((length-1)/3))
  (( unit < ${#units[@]} )) || unit=$((${#units[@]}-1))
  integer_digits=$((length-unit*3))
  whole="${bytes:0:integer_digits}"
  tenths="${bytes:integer_digits:1}"
  hundredths="${bytes:$((integer_digits+1)):1}"
  [[ -n "$tenths" ]] || tenths=0
  [[ -n "$hundredths" ]] || hundredths=0
  if (( 10#$hundredths >= 5 )); then
    if (( 10#$tenths == 9 )); then
      whole=$((10#$whole+1))
      tenths=0
    else
      tenths=$((10#$tenths+1))
    fi
  else
    tenths=$((10#$tenths))
  fi
  if (( tenths == 0 )); then
    output_ref="$whole ${units[$unit]}"
  else
    output_ref="$whole.$tenths ${units[$unit]}"
  fi
}

dual_panel_now_ns() {
  date +%s%N
}

dual_panel_run_progress_callback() {
  local callback="$1" prefix="$2" loaded="$3" total="$4"
  local elapsed_name="$5" count_name="$6" timing_enabled="${7:-false}"
  local callback_start=0 callback_end=0 status=0
  local -n elapsed_ref="$elapsed_name"
  local -n count_ref="$count_name"

  [[ "$timing_enabled" == true ]] && callback_start=$(dual_panel_now_ns)
  "$callback" "$prefix" "$loaded" "$total" loaded || status=$?
  count_ref=$((count_ref+1))
  if [[ "$timing_enabled" == true ]]; then
    callback_end=$(dual_panel_now_ns)
    elapsed_ref=$((elapsed_ref+(callback_end-callback_start)/1000000))
  fi
  return "$status"
}

dual_panel_poll_loading_key() {
  local prefix="$1" loaded="$2" total="$3" callback="$4"
  local elapsed_name="$5" count_name="$6" timing_enabled="${7:-false}"
  if ! dual_panel_read_key 0.001; then
    return 0
  fi
  if [[ "$MFS_KEY" == $'\t' ]]; then
    [[ "$active" == local ]] && active=mfs || active=local
    dual_panel_run_progress_callback "$callback" "$prefix" "$loaded" "$total" \
      "$elapsed_name" "$count_name" "$timing_enabled"
  else
    case "$MFS_KEY" in
      b|c|d|e|m|x) : ;;
      *) pending_keys+=("$MFS_KEY") ;;
    esac
  fi
}

dual_panel_read_projected_listing() {
  local prefix="$1" dir="$2" rows_file="$3" progress_callback="${4:-}"
  local raw_total name type size expected_count decoded_count=0 last_progress=0 parent_count=0
  local batch_size=25 render_interval=1500 key_poll_interval=500
  local target_count next_poll_count remaining_entries field_limit i
  local interactive="${5:-false}"
  local timing_file="${6:-}" timing_enabled=false decode_start=0 decode_end=0
  local decode_ms=0 render_elapsed_ms=0 render_callback_count=0
  local -a batch_fields=() previous_names=() previous_types=() previous_sizes=()
  local -n names_ref="${prefix}_names"
  local -n types_ref="${prefix}_types"
  local -n sizes_ref="${prefix}_sizes"

  if [[ -n "$timing_file" ]]; then
    timing_enabled=true
    decode_start=$(dual_panel_now_ns)
  fi
  exec 3< "$rows_file" || return 1
  if ! IFS= read -r -d '' raw_total <&3 || [[ ! "$raw_total" =~ ^[0-9]+$ ]]; then
    exec 3<&-
    return 1
  fi
  [[ "$dir" == / ]] || parent_count=1
  expected_count=$((raw_total+parent_count))
  previous_names=("${names_ref[@]}")
  previous_types=("${types_ref[@]}")
  previous_sizes=("${sizes_ref[@]}")
  names_ref=(); types_ref=(); sizes_ref=()
  if [[ "$dir" != / ]]; then
    names_ref+=('..'); types_ref+=(3); sizes_ref+=('')
    decoded_count=1
  fi
  while (( decoded_count < expected_count )); do
    if (( decoded_count < batch_size )); then
      target_count=$batch_size
    else
      target_count=$(((decoded_count/render_interval+1)*render_interval))
      if [[ "$interactive" == true ]]; then
        next_poll_count=$(((decoded_count/key_poll_interval+1)*key_poll_interval))
        (( next_poll_count >= target_count )) || target_count=$next_poll_count
      fi
    fi
    (( target_count <= expected_count )) || target_count=$expected_count
    remaining_entries=$((target_count-decoded_count))
    field_limit=$((remaining_entries*3))
    batch_fields=()
    mapfile -d '' -n "$field_limit" -t batch_fields <&3
    (( ${#batch_fields[@]} == field_limit )) || {
      exec 3<&-
      names_ref=("${previous_names[@]}")
      types_ref=("${previous_types[@]}")
      sizes_ref=("${previous_sizes[@]}")
      return 1
    }
    for ((i=0; i<field_limit; i+=3)); do
      name="${batch_fields[$i]}"
      type="${batch_fields[$((i+1))]}"
      size="${batch_fields[$((i+2))]}"
      if [[ ! "$type" =~ ^[0-9]+$ || ! "$size" =~ ^[0-9]+$ ]]; then
        exec 3<&-
        names_ref=("${previous_names[@]}")
        types_ref=("${previous_types[@]}")
        sizes_ref=("${previous_sizes[@]}")
        return 1
      fi
      names_ref+=("$name"); types_ref+=("$type"); sizes_ref+=("$size")
      decoded_count=$((decoded_count+1))
    done
    if [[ -n "$progress_callback" ]] &&
       { (( decoded_count == batch_size )) || (( decoded_count % render_interval == 0 )) ||
         (( decoded_count == expected_count )); }; then
      dual_panel_run_progress_callback "$progress_callback" "$prefix" \
        "$decoded_count" "$expected_count" render_elapsed_ms render_callback_count \
        "$timing_enabled" || {
        exec 3<&-
        names_ref=("${previous_names[@]}")
        types_ref=("${previous_types[@]}")
        sizes_ref=("${previous_sizes[@]}")
        return 1
      }
      last_progress=$decoded_count
    fi
    if [[ "$interactive" == true ]] &&
       { (( decoded_count == batch_size )) || (( decoded_count % key_poll_interval == 0 )) ||
         (( decoded_count == expected_count )); }; then
      dual_panel_poll_loading_key "$prefix" "$decoded_count" "$expected_count" \
        "$progress_callback" render_elapsed_ms render_callback_count "$timing_enabled" || {
          exec 3<&-
          names_ref=("${previous_names[@]}")
          types_ref=("${previous_types[@]}")
          sizes_ref=("${previous_sizes[@]}")
          return 1
        }
    fi
  done
  exec 3<&-
  if (( decoded_count != expected_count )); then
    names_ref=("${previous_names[@]}")
    types_ref=("${previous_types[@]}")
    sizes_ref=("${previous_sizes[@]}")
    return 1
  fi
  if [[ -n "$progress_callback" ]] &&
     { (( decoded_count != last_progress )) || (( expected_count == 0 )); }; then
    if ! dual_panel_run_progress_callback "$progress_callback" "$prefix" \
      "$decoded_count" "$expected_count" render_elapsed_ms render_callback_count \
      "$timing_enabled"; then
      names_ref=("${previous_names[@]}")
      types_ref=("${previous_types[@]}")
      sizes_ref=("${previous_sizes[@]}")
      return 1
    fi
  fi
  if [[ "$interactive" == true ]] && (( expected_count == 0 || expected_count % key_poll_interval != 0 )); then
    dual_panel_poll_loading_key "$prefix" "$decoded_count" "$expected_count" \
      "$progress_callback" render_elapsed_ms render_callback_count "$timing_enabled" || {
        names_ref=("${previous_names[@]}")
        types_ref=("${previous_types[@]}")
        sizes_ref=("${previous_sizes[@]}")
        return 1
      }
  fi
  if [[ "$timing_enabled" == true ]]; then
    decode_end=$(dual_panel_now_ns)
    decode_ms=$(((decode_end-decode_start)/1000000-render_elapsed_ms))
    (( decode_ms >= 0 )) || decode_ms=0
    printf 'decode_ms=%s\nrender_ms=%s\nrender_callbacks=%s\n' \
      "$decode_ms" "$render_elapsed_ms" "$render_callback_count" >> "$timing_file"
  fi
}

dual_panel_commit_projected_listing() {
  local prefix="$1" dir="$2" listing="$3" rows_file="$4" progress_callback="${5:-}"
  local interactive="${6:-false}" timing_file="${7:-}"
  local -n listing_ref="${prefix}_listing"
  if ! dual_panel_read_projected_listing "$prefix" "$dir" "$rows_file" \
    "$progress_callback" "$interactive" "$timing_file"; then
    return 1
  fi
  # The validated source is cached for local re-sorting without another node query.
  listing_ref="$listing"
}

dual_panel_load_listing() {
  local dir="$1" prefix="$2" listing="$3"
  local sort_key="${4:-default}" sort_order="${5:-asc}" progress_callback="${6:-}"
  local interactive="${7:-false}" rows_file
  rows_file=$(mktemp "${TMPDIR:-/tmp}/ipfs-http-dual-rows.XXXXXXXX") || return 1
  if ! printf '%s' "$listing" | dual_panel_project_listing /dev/stdin "$rows_file" \
    "$sort_key" "$sort_order"; then
    rm -f -- "$rows_file"
    return 1
  fi
  dual_panel_commit_projected_listing "$prefix" "$dir" "$listing" "$rows_file" \
    "$progress_callback" "$interactive" || {
      rm -f -- "$rows_file"
      return 1
    }
  rm -f -- "$rows_file"
}

dual_panel_sort_loaded() {
  local prefix="$1" dir="$2" key="$3" order="$4"
  local -n listing_ref="${prefix}_listing"
  dual_panel_load_listing "$dir" "$prefix" "$listing_ref" "$key" "$order"
}

dual_panel_prepare_mfs_listing() {
  local dir="$1" listing_file="$2" rows_file="$3"
  local sort_key="$4" sort_order="$5" phase_file="${6:-}" timing_file="${7:-}"
  local api_start=0 api_end=0 projection_start=0 projection_end=0
  local api_ms=0 projection_ms=0
  local timing_enabled=false
  [[ -n "$timing_file" ]] && timing_enabled=true

  [[ -z "$phase_file" ]] || printf 'querying\n' > "$phase_file"
  if [[ "$timing_enabled" == true ]]; then api_start=$(dual_panel_now_ns); fi
  if ! dual_rpc_list "$dir" > "$listing_file" 2>/dev/null; then
    [[ -z "$phase_file" ]] || printf 'failed\n' > "$phase_file"
    return 1
  fi
  if [[ "$timing_enabled" == true ]]; then
    api_end=$(dual_panel_now_ns)
    api_ms=$(((api_end-api_start)/1000000))
  fi

  [[ -z "$phase_file" ]] || printf 'projecting\n' > "$phase_file"
  if [[ "$timing_enabled" == true ]]; then projection_start=$(dual_panel_now_ns); fi
  if ! dual_panel_project_listing "$listing_file" "$rows_file" "$sort_key" "$sort_order"; then
    [[ -z "$phase_file" ]] || printf 'failed\n' > "$phase_file"
    return 1
  fi
  if [[ "$timing_enabled" == true ]]; then
    projection_end=$(dual_panel_now_ns)
    projection_ms=$(((projection_end-projection_start)/1000000))
    printf 'api_ms=%s\nprojection_ms=%s\n' "$api_ms" "$projection_ms" > "$timing_file"
  fi
  [[ -z "$phase_file" ]] || printf 'ready\n' > "$phase_file"
}

dual_panel_load() {
  local backend="$1" dir="$2" prefix="$3" listing listing_file rows_file phase_file timing_file='' status
  local sort_key="${4:-default}" sort_order="${5:-asc}"
  local progress_callback="${6:-}" responsive="${7:-false}" timing_output_name="${8:-}"
  local timing_api_ms=0 timing_projection_ms=0 timing_decode_ms=0 timing_render_ms=0
  local timing_render_callbacks=0 timing_key value
  local timing_report=''
  if [[ -n "$timing_output_name" ]]; then
    local -n timing_output_ref="$timing_output_name"
  fi
  if dual_panel_is_local "$backend"; then
    listing=$(dual_local_list "$dir") || return 1
    dual_panel_load_listing "$dir" "$prefix" "$listing" \
      "$sort_key" "$sort_order" "$progress_callback"
    return $?
  fi

  listing_file=$(mktemp "${TMPDIR:-/tmp}/ipfs-http-dual-listing.XXXXXXXX") || return 1
  rows_file=$(mktemp "${TMPDIR:-/tmp}/ipfs-http-dual-rows.XXXXXXXX") || {
    rm -f -- "$listing_file"
    return 1
  }
  phase_file=$(mktemp "${TMPDIR:-/tmp}/ipfs-http-dual-phase.XXXXXXXX") || {
    rm -f -- "$listing_file" "$rows_file"
    return 1
  }
  if [[ "${MFS_DEBUG_TIMING:-0}" == 1 && -n "$timing_output_name" ]]; then
    timing_file=$(mktemp "${TMPDIR:-/tmp}/ipfs-http-dual-timing.XXXXXXXX") || {
      rm -f -- "$listing_file" "$rows_file" "$phase_file"
      return 1
    }
  fi
  printf 'querying\n' > "$phase_file"
  if [[ "$responsive" == true ]]; then
    DUAL_PANEL_MFS_LISTING_FILE="$listing_file"
    DUAL_PANEL_MFS_ROWS_FILE="$rows_file"
    DUAL_PANEL_MFS_PHASE_FILE="$phase_file"
    DUAL_PANEL_MFS_TIMING_FILE="$timing_file"
    dual_panel_prepare_mfs_listing "$dir" "$listing_file" "$rows_file" \
      "$sort_key" "$sort_order" "$phase_file" "$timing_file" &
    DUAL_PANEL_MFS_JOB_PID=$!
    local displayed_phase=querying current_phase
    dual_panel_render_progress "$prefix" 0 0 "$displayed_phase"
    while kill -0 "$DUAL_PANEL_MFS_JOB_PID" 2>/dev/null; do
      current_phase=$(<"$phase_file")
      if [[ "$current_phase" == projecting && "$displayed_phase" != projecting ]]; then
        displayed_phase=projecting
        dual_panel_render_progress "$prefix" 0 0 "$displayed_phase"
      fi
      if dual_panel_read_key 0.05; then
        if [[ "$MFS_KEY" == $'\t' ]]; then
          [[ "$active" == local ]] && active=mfs || active=local
          dual_panel_render_progress "$prefix" 0 0 "$displayed_phase"
        else
          case "$MFS_KEY" in
            b|c|d|e|m|x) : ;;
            *) pending_keys+=("$MFS_KEY") ;;
          esac
        fi
      else
        status=$?
        if (( status <= 128 )); then
          kill "$DUAL_PANEL_MFS_JOB_PID" 2>/dev/null || :
          wait "$DUAL_PANEL_MFS_JOB_PID" 2>/dev/null || :
          DUAL_PANEL_MFS_JOB_PID=''
          rm -f -- "$listing_file" "$rows_file" "$phase_file" ${timing_file:+"$timing_file"}
          DUAL_PANEL_MFS_LISTING_FILE=''; DUAL_PANEL_MFS_ROWS_FILE=''
          DUAL_PANEL_MFS_PHASE_FILE=''; DUAL_PANEL_MFS_TIMING_FILE=''
          return 1
        fi
      fi
    done
    if wait "$DUAL_PANEL_MFS_JOB_PID"; then status=0; else status=$?; fi
    DUAL_PANEL_MFS_JOB_PID=''
    (( status == 0 )) || {
      rm -f -- "$listing_file" "$rows_file" "$phase_file" ${timing_file:+"$timing_file"}
      DUAL_PANEL_MFS_LISTING_FILE=''; DUAL_PANEL_MFS_ROWS_FILE=''
      DUAL_PANEL_MFS_PHASE_FILE=''; DUAL_PANEL_MFS_TIMING_FILE=''
      return 1
    }
    current_phase=$(<"$phase_file")
    if [[ "$current_phase" == ready && "$displayed_phase" != projecting ]]; then
      dual_panel_render_progress "$prefix" 0 0 projecting
    fi
    listing=$(<"$listing_file")
    dual_panel_commit_projected_listing "$prefix" "$dir" "$listing" "$rows_file" \
      "$progress_callback" true "$timing_file"
    status=$?
  else
    if dual_panel_prepare_mfs_listing "$dir" "$listing_file" "$rows_file" \
      "$sort_key" "$sort_order" "$phase_file" "$timing_file"; then
      listing=$(<"$listing_file")
      dual_panel_commit_projected_listing "$prefix" "$dir" "$listing" "$rows_file" \
        "$progress_callback" "$responsive" "$timing_file"
      status=$?
    else
      status=1
    fi
  fi
  if [[ "$status" == 0 && -n "$timing_file" ]]; then
    while IFS='=' read -r timing_key value; do
      case "$timing_key" in
        api_ms) timing_api_ms="$value" ;;
        projection_ms) timing_projection_ms="$value" ;;
        decode_ms) timing_decode_ms="$value" ;;
        render_ms) timing_render_ms="$value" ;;
        render_callbacks) timing_render_callbacks="$value" ;;
      esac
    done < "$timing_file"
    timing_report="MFS timing: API ${timing_api_ms}ms; jq ${timing_projection_ms}ms; decode ${timing_decode_ms}ms; render ${timing_render_ms}ms (${timing_render_callbacks} callbacks)."
    [[ -z "$timing_output_name" ]] || timing_output_ref+="${timing_report}"$'\n'
  fi
  rm -f -- "$listing_file" "$rows_file" "$phase_file" ${timing_file:+"$timing_file"}
  DUAL_PANEL_MFS_LISTING_FILE=''; DUAL_PANEL_MFS_ROWS_FILE=''
  DUAL_PANEL_MFS_PHASE_FILE=''; DUAL_PANEL_MFS_TIMING_FILE=''
  return "$status"
}

dual_panel_entry_line() {
  local output_name="$1" prefix="$2" index="$3" width="$4"
  local color="${5:-}" reset="${6:-}"
  local -n names_ref="${prefix}_names"
  local -n types_ref="${prefix}_types"
  local -n sizes_ref="${prefix}_sizes"
  local -n output_ref="$output_name"
  local type_label size name rendered_line size_start size_length

  case "${types_ref[$index]}" in
    1|3) type_label=DIR; size='-' ;;
    2) type_label=LINK; size='-' ;;
    *) type_label=FILE; dual_panel_human_size size "${sizes_ref[$index]:-0}" ;;
  esac
  printf -v name '%q' "${names_ref[$index]}"
  if dual_panel_mark_index "$prefix" "${names_ref[$index]}" >/dev/null; then
    name="[*] $name"
  fi
  printf -v rendered_line '%-4s %8s  %s' "$type_label" "$size" "$name"
  printf -v rendered_line '%-*.*s' "$width" "$width" "$rendered_line"

  # Apply ANSI after clipping so color codes do not affect column widths.
  size_length=${#size}
  size_start=5
  (( size_length < 8 )) && size_start=$((size_start+8-size_length))
  if [[ "$type_label" == FILE && "$size" != - && -n "$color" ]] &&
     (( size_start < ${#rendered_line} )); then
    (( size_length <= ${#rendered_line}-size_start )) || size_length=$((${#rendered_line}-size_start))
    if (( size_length > 0 )); then
      output_ref="${rendered_line:0:size_start}${color}${rendered_line:size_start:size_length}${reset}${rendered_line:$((size_start+size_length))}"
      return
    fi
  fi
  output_ref="$rendered_line"
}

dual_panel_index_of() {
  local prefix="$1" wanted="$2" i
  local -n names_ref="${prefix}_names"
  for i in "${!names_ref[@]}"; do
    if [[ "${names_ref[$i]}" == "$wanted" ]]; then
      printf '%s' "$i"
      return 0
    fi
  done
  return 1
}

dual_panel_apply_filter() {
  local prefix="$1" query="$2" preferred_name='' target_name='' i name lower_query
  local -n names_ref="${prefix}_names"
  local -n types_ref="${prefix}_types"
  local -n sizes_ref="${prefix}_sizes"
  local -n selected_ref="${prefix}_selected"
  local -n all_names_ref="${prefix}_all_names"
  local -n all_types_ref="${prefix}_all_types"
  local -n all_sizes_ref="${prefix}_all_sizes"
  local -n restore_name_ref="${prefix}_filter_restore_name"
  local -a filtered_names=() filtered_types=() filtered_sizes=()

  if (( $# >= 3 )); then
    preferred_name="$3"
  elif (( selected_ref >= 0 && selected_ref < ${#names_ref[@]} )); then
    preferred_name="${names_ref[$selected_ref]}"
  fi

  if [[ -z "$query" ]]; then
    names_ref=("${all_names_ref[@]}")
    types_ref=("${all_types_ref[@]}")
    sizes_ref=("${all_sizes_ref[@]}")
    target_name="$preferred_name"
    [[ -n "$target_name" ]] || target_name="$restore_name_ref"
    restore_name_ref=''
  else
    [[ -n "$restore_name_ref" ]] || restore_name_ref="$preferred_name"
    target_name="$preferred_name"
    [[ -n "$target_name" ]] || target_name="$restore_name_ref"
    lower_query="${query,,}"
    for i in "${!all_names_ref[@]}"; do
      name="${all_names_ref[$i]}"
      if [[ "${all_types_ref[$i]}" == 3 ||
            "${name,,}" == *"$lower_query"* ]]; then
        filtered_names+=("$name")
        filtered_types+=("${all_types_ref[$i]}")
        filtered_sizes+=("${all_sizes_ref[$i]}")
      fi
    done
    names_ref=("${filtered_names[@]}")
    types_ref=("${filtered_types[@]}")
    sizes_ref=("${filtered_sizes[@]}")
  fi

  selected_ref=0
  if [[ -n "$target_name" ]]; then
    selected_ref=$(dual_panel_index_of "$prefix" "$target_name") || selected_ref=0
  fi
  if [[ -n "$query" && "${types_ref[$selected_ref]:-}" == 3 ]]; then
    for i in "${!types_ref[@]}"; do
      if [[ "${types_ref[$i]}" != 3 ]]; then
        selected_ref="$i"
        break
      fi
    done
  fi
  (( selected_ref < ${#names_ref[@]} )) || selected_ref=$((${#names_ref[@]}-1))
  (( selected_ref >= 0 )) || selected_ref=0
}

dual_panel_snapshot_filter() {
  local prefix="$1" query="$2" preferred_name=''
  local -n names_ref="${prefix}_names"
  local -n types_ref="${prefix}_types"
  local -n sizes_ref="${prefix}_sizes"
  local -n selected_ref="${prefix}_selected"
  local -n all_names_ref="${prefix}_all_names"
  local -n all_types_ref="${prefix}_all_types"
  local -n all_sizes_ref="${prefix}_all_sizes"

  if (( $# >= 3 )); then
    preferred_name="$3"
  elif (( selected_ref >= 0 && selected_ref < ${#names_ref[@]} )); then
    preferred_name="${names_ref[$selected_ref]}"
  fi
  all_names_ref=("${names_ref[@]}")
  all_types_ref=("${types_ref[@]}")
  all_sizes_ref=("${sizes_ref[@]}")
  dual_panel_apply_filter "$prefix" "$query" "$preferred_name"
}

dual_panel_filter_match_count() {
  local prefix="$1" i count=0
  local -n types_ref="${prefix}_types"
  for i in "${!types_ref[@]}"; do
    [[ "${types_ref[$i]}" == 3 ]] || count=$((count+1))
  done
  printf '%s' "$count"
}

dual_panel_filter_listing() {
  local listing="$1" query="$2" lower_query name i
  local -a fields=() matches=()
  [[ -n "$query" ]] || { printf '%s' "$listing"; return 0; }
  lower_query="${query,,}"
  mapfile -d '' -t fields < <(
    jq -rj '.Entries[]? | .Name, "\u0000", (. | tojson), "\u0000"' \
      <<< "$listing"
  )
  for ((i=0; i+1<${#fields[@]}; i+=2)); do
    name="${fields[$i]}"
    if [[ "${name,,}" == *"$lower_query"* ]]; then
      matches+=("${fields[$((i+1))]}")
    fi
  done
  if (( ${#matches[@]} == 0 )); then
    jq -cn '{Entries:[]}'
  else
    printf '%s\n' "${matches[@]}" | jq -cs '{Entries:.}'
  fi
}

dual_panel_apply_sort() {
  local prefix="$1" dir="$2" key="$3" order="$4" restore_name=''
  local -n selected_ref="${prefix}_selected"
  local -n names_ref="${prefix}_names"
  if (( selected_ref >= 0 && selected_ref < ${#names_ref[@]} )); then
    restore_name="${names_ref[$selected_ref]}"
  fi
  dual_panel_sort_loaded "$prefix" "$dir" "$key" "$order" || return 1
  if [[ -n "$restore_name" ]]; then
    selected_ref=$(dual_panel_index_of "$prefix" "$restore_name") || selected_ref=0
  fi
  (( selected_ref < ${#names_ref[@]} )) || selected_ref=$((${#names_ref[@]}-1))
  (( selected_ref >= 0 )) || selected_ref=0
}

dual_panel_path_text() {
  local label="$1" path width="$3" available
  path=$(printf '%q' "$2")
  available=$((width-${#label}-1))
  if (( available < 1 )); then
    printf '%.*s' "$width" "$label"
  elif (( ${#path} > available )); then
    available=$((width-${#label}-4))
    (( available > 0 )) || available=1
    printf '%s ...%s' "$label" "${path: -available}"
  else
    printf '%s %s' "$label" "$path"
  fi
}

dual_panel_sort_description() {
  local key="$1" order="$2" label
  case "$key" in
    name) label=Name ;;
    type) label=Type ;;
    size) label=Size ;;
    *) printf 'Original'; return ;;
  esac
  printf '%s %s' "$label" "$order"
}

dual_panel_table_header() {
  local width="$1" key="$2" order="$3" description line
  description=$(dual_panel_sort_description "$key" "$order")
  printf -v line '%-4s %8s  %s  [%s]' 'Type' 'Size' 'Name' "$description"
  printf '%-*.*s' "$width" "$width" "$line"
}

dual_panel_footer_line() {
  local width="$1" shortcuts="$2" status="$3"
  local left_width status_color="$UI_ACCENT" left
  if [[ -z "$status" ]]; then
    printf -v left '%-*.*s' "$width" "$width" "$shortcuts"
    printf '%s%s%s\n' "$UI_MUTED" "$left" "$UI_RESET"
    return
  fi
  (( ${#status} <= width-2 )) || status="${status:0:$((width-2))}"
  left_width=$((width-${#status}-2))
  (( left_width >= 0 )) || left_width=0
  printf -v left '%-*.*s' "$left_width" "$left_width" "$shortcuts"
  [[ "$status" != *100% ]] || status_color="$UI_SUCCESS"
  printf '%s%s  %s%s%s\n' "$UI_MUTED" "$left" "$status_color" "$status" "$UI_RESET"
}

# Pure presentation of the active panel's loaded data. No provider calls.
# A second line is used only when the existing layout leaves a spare row.
dual_panel_status_lines() {
  local output_name="$1" prefix="$2" selected_index="$3" query="$4"
  local width="$5" slots="$6" marks_label="${7:-0 marked (0 hidden)}"
  local -n status_output="$output_name" status_types="${prefix}_types"
  local count=0 position=0 entry_index label position_text line help filter_text quoted available suffix
  local marked="${marks_label%% marked*}" hidden="${marks_label#* (}" compact=false
  local selected_type=''
  hidden="${hidden% hidden)}"
  if (( selected_index >= 0 && selected_index < ${#status_types[@]} )); then
    selected_type="${status_types[$selected_index]}"
  fi
  label=$(dual_panel_label "$prefix")
  for entry_index in "${!status_types[@]}"; do
    [[ "${status_types[$entry_index]}" == 3 ]] && continue
    count=$((count+1))
    (( entry_index != selected_index )) || position=$count
  done
  if [[ "$selected_type" == 3 ]]; then
    position_text="$label | Parent | $count entries"
  else
    position_text="$label | Entry $position/$count"
  fi
  help='Space mark | A all | U clear | V invert'
  if [[ "$marks_label" != '0 marked (0 hidden)' ]]; then
    help='C/M/D: all marked (hidden included)'
  fi
  status_output=()
  line="$position_text | $marks_label"
  if (( width < 53 )); then
    if [[ "$selected_type" == 3 ]]; then
      line="$label Parent ($count)"
    else line="$label $position/$count"; fi
    line+=" | M:$marked H:$hidden"
    (( slots > 1 )) || compact=true
  fi
  if [[ -n "$query" ]]; then
    quoted=$(printf '%q' "$query")
    suffix=" ($count matches)"
    if (( slots > 1 )); then available=$((width-8-${#suffix}))
    else available=$((width-${#line}-3-8-${#suffix})); fi
    if [[ "$compact" == true ]]; then
      suffix=''
      available=$((width-${#line}-6))
    fi
    (( available >= 4 )) || available=4
    if (( ${#quoted} > available )); then quoted="${quoted:0:$((available-3))}..."; fi
    if [[ "$compact" == true ]]; then filter_text="F: $quoted"
    else filter_text="Filter: $quoted$suffix"; fi
  fi
  if (( slots > 1 )); then
    status_output+=("$line")
    if [[ -n "$query" ]]; then
      line="$filter_text"
      help='F changes; Esc clears'
    else line="$help"; help='C copy | M move | D delete'; fi
  elif [[ -n "$query" ]]; then
    line+=" | $filter_text"
    help='F changes; Esc clears'
  fi
  if (( ${#line}+3+${#help} <= width )); then line+=" | $help"; fi
  status_output+=("$line")
}

dual_panel_frame() {
  local rows="$1" cols="$2" active="$3" local_dir="$4" mfs_dir="$5"
  local local_selected="$6" local_offset="$7" mfs_selected="$8" mfs_offset="$9"
  local local_error="${10}" mfs_error="${11}" message="${12}"
  local local_sort_key="${13:-default}" local_sort_order="${14:-asc}"
  local mfs_sort_key="${15:-default}" mfs_sort_order="${16:-asc}"
  local transfer_status="${17:-${DUAL_PANEL_TRANSFER_STATUS:-}}"
  local local_filter="${18:-}" mfs_filter="${19:-}" active_filter=''
  local local_marks_label mfs_marks_label
  local_marks_label=$(dual_panel_mark_counts local)
  mfs_marks_label=$(dual_panel_mark_counts mfs)
  [[ "$active" == local ]] && active_filter="$local_filter" || active_filter="$mfs_filter"
  local width horizontal local_width local_content_width mfs_width height row i left right line separator local_label mfs_label
  local title_padding title_right status_slots status_index status_prefix status_selected
  local shortcut_rows=1 active_marks_label status_color
  local -a status_lines=()
  local title='IPFS HTTP CLI - Local + MFS'
  [[ "${DUAL_PANEL_MODE:-local}" != mfs ]] || title='IPFS HTTP CLI - MFS + MFS'
  [[ -z "${ACTIVE_PROFILE:-}" ]] || title+=" | $ACTIVE_PROFILE"
  local reset="$UI_RESET" title_color="$UI_TITLE" muted="$UI_MUTED" size_color="$UI_FILE_SIZE"
  local folder="$UI_ACCENT" selected_color="$UI_SELECTED" active_color="$UI_SELECTED"
  width=$((cols-1)); (( width > 1 )) || width=20
  if (( cols < 40 || rows < 12 )); then
    printf -v line '%-*.*s' "$width" "$width" "$title"
    printf '%s\n' "$line"
    printf -v line '%-*.*s' "$width" "$width" 'Terminal is too small for the dual-pane browser.'
    printf '%s\n' "$line"
    printf -v line '%-*.*s' "$width" "$width" 'Resize to 40 columns x 12 rows. Q/Esc: exit.'
    printf '%s\n' "$line"
    printf -v line '%-*.*s' "$width" "$width" "$message"
    printf '%s\n' "$line"
    return
  fi
  horizontal=false
  (( cols >= 82 )) && horizontal=true
  title="${title:0:width}"
  title_padding=$(((width-${#title})/2))
  title_right=$((width-title_padding-${#title}))
  printf -v line '%*s%s%*s' "$title_padding" '' "$title" "$title_right" ''
  printf '%s\n' "$title_color$line$reset"
  if [[ "$horizontal" == true ]]; then
    local_width=$(((width-3)/2)); mfs_width=$((width-3-local_width))
    local_content_width=$((local_width-1))
    local_label="$([[ "$active" == local ]] && printf "> " || printf "  ")$(dual_panel_label local)"
    mfs_label="$([[ "$active" == mfs ]] && printf "> " || printf "  ")$(dual_panel_label mfs)"
    [[ -n "$local_error" ]] && local_label+=' [!]'
    [[ -n "$mfs_error" ]] && mfs_label+=' [!]'
    [[ -z "$local_filter" ]] || local_label+=' [F]'
    [[ -z "$mfs_filter" ]] || mfs_label+=' [F]'
    [[ -z "$local_marks_label" ]] || local_label+=" [$local_marks_label]"
    [[ -z "$mfs_marks_label" ]] || mfs_label+=" [$mfs_marks_label]"
    local_label+=':'; mfs_label+=':'
    left=$(dual_panel_path_text "$local_label" "$local_dir" "$local_content_width")
    printf -v left '%-*.*s' "$local_content_width" "$local_content_width" "$left"
    left=" $left"
    right=$(dual_panel_path_text "$mfs_label" "$mfs_dir" "$mfs_width")
    printf -v right '%-*.*s' "$mfs_width" "$mfs_width" "$right"
    [[ "$active" == local ]] && left="$active_color$left$reset"
    [[ "$active" == mfs ]] && right="$active_color$right$reset"
    printf '%s | %s\n' "$left" "$right"
    left=$(dual_panel_table_header "$local_content_width" "$local_sort_key" "$local_sort_order")
    left=" $left"
    right=$(dual_panel_table_header "$mfs_width" "$mfs_sort_key" "$mfs_sort_order")
    printf '%s%s%s | %s%s%s\n' "$muted" "$left" "$reset" "$muted" "$right" "$reset"
    height=$((rows-5)); (( height > 0 )) || height=1
    for ((row=0; row<height; row++)); do
      i=$((local_offset+row)); left=''
      if (( i < ${#local_names[@]} )); then
        if [[ "$active" == local && $i -eq $local_selected ]]; then
          dual_panel_entry_line left local "$i" "$local_content_width"
          left=" $left"
          left="$selected_color$left$reset"
        elif [[ "${local_types[$i]}" == 1 || "${local_types[$i]}" == 3 ]]; then
          dual_panel_entry_line left local "$i" "$local_content_width"
          left=" $left"
          left="$folder$left$reset"
        else
          dual_panel_entry_line left local "$i" "$local_content_width" "$size_color" "$reset"
          left=" $left"
        fi
      elif (( row == 0 && ${#local_names[@]} == 0 )); then
        printf -v left '%-*.*s' "$local_content_width" "$local_content_width" '(empty)'
        left=" $left"
      else
        printf -v left '%-*s' "$local_content_width" ''
        left=" $left"
      fi
      i=$((mfs_offset+row)); right=''
      if (( i < ${#mfs_names[@]} )); then
        if [[ "$active" == mfs && $i -eq $mfs_selected ]]; then
          dual_panel_entry_line right mfs "$i" "$mfs_width"
          right="$selected_color$right$reset"
        elif [[ "${mfs_types[$i]}" == 1 || "${mfs_types[$i]}" == 3 ]]; then
          dual_panel_entry_line right mfs "$i" "$mfs_width"
          right="$folder$right$reset"
        else
          dual_panel_entry_line right mfs "$i" "$mfs_width" "$size_color" "$reset"
        fi
      elif (( row == 0 && ${#mfs_names[@]} == 0 )); then
        printf -v right '%-*.*s' "$mfs_width" "$mfs_width" '(empty)'
      else
        printf -v right '%-*s' "$mfs_width" ''
      fi
      printf '%s | %s\n' "$left" "$right"
    done
  else
    local_content_width=$((width-1))
    local_label="$([[ "$active" == local ]] && printf "> " || printf "  ")$(dual_panel_label local)"
    [[ -n "$local_error" ]] && local_label+=' [!]'
    [[ -z "$local_filter" ]] || local_label+=' [F]'
    [[ -z "$local_marks_label" ]] || local_label+=" [$local_marks_label]"
    local_label+=':'
    left=$(dual_panel_path_text "$local_label" "$local_dir" "$local_content_width")
    printf -v left '%-*.*s' "$local_content_width" "$local_content_width" "$left"
    left=" $left"
    [[ "$active" == local ]] && left="$active_color$left$reset"
    printf '%s\n' "$left"
    line=$(dual_panel_table_header "$local_content_width" "$local_sort_key" "$local_sort_order")
    line=" $line"
    printf '%s%s%s\n' "$muted" "$line" "$reset"
    height=$(((rows-9)/2)); (( height > 0 )) || height=1
    for ((row=0; row<height; row++)); do
      i=$((local_offset+row))
        if (( i < ${#local_names[@]} )); then
        if [[ "$active" == local && $i -eq $local_selected ]]; then
          dual_panel_entry_line line local "$i" "$local_content_width"
          line=" $line"
          line="$selected_color$line$reset"
        elif [[ "${local_types[$i]}" == 1 || "${local_types[$i]}" == 3 ]]; then
          dual_panel_entry_line line local "$i" "$local_content_width"
          line=" $line"
          line="$folder$line$reset"
        else
          dual_panel_entry_line line local "$i" "$local_content_width" "$size_color" "$reset"
          line=" $line"
        fi
        printf '%s\n' "$line"
        elif (( row == 0 && ${#local_names[@]} == 0 )); then
        printf ' %s\n' "$(printf '%-*s' "$local_content_width" '(empty)')"
      else printf '%*s\n' "$width" ''; fi
    done
    printf -v separator '%*s' "$width" ''; separator="${separator// /-}"
    printf '%s%s%s\n' "$muted" "$separator" "$reset"
    mfs_label="$([[ "$active" == mfs ]] && printf "> " || printf "  ")$(dual_panel_label mfs)"
    [[ -n "$mfs_error" ]] && mfs_label+=' [!]'
    [[ -z "$mfs_filter" ]] || mfs_label+=' [F]'
    [[ -z "$mfs_marks_label" ]] || mfs_label+=" [$mfs_marks_label]"
    mfs_label+=':'
    left=$(dual_panel_path_text "$mfs_label" "$mfs_dir" "$width")
    printf -v left '%-*.*s' "$width" "$width" "$left"
    [[ "$active" == mfs ]] && left="$active_color$left$reset"
    printf '%s\n' "$left"
    line=$(dual_panel_table_header "$width" "$mfs_sort_key" "$mfs_sort_order")
    printf '%s%s%s\n' "$muted" "$line" "$reset"
    for ((row=0; row<height; row++)); do
      i=$((mfs_offset+row))
      if (( i < ${#mfs_names[@]} )); then
        if [[ "$active" == mfs && $i -eq $mfs_selected ]]; then
          dual_panel_entry_line line mfs "$i" "$width"
          line="$selected_color$line$reset"
        elif [[ "${mfs_types[$i]}" == 1 || "${mfs_types[$i]}" == 3 ]]; then
          dual_panel_entry_line line mfs "$i" "$width"
          line="$folder$line$reset"
        else dual_panel_entry_line line mfs "$i" "$width" "$size_color" "$reset"; fi
        printf '%s\n' "$line"
      elif (( row == 0 && ${#mfs_names[@]} == 0 )); then printf '%s\n' '(empty)'
      else printf '\n'; fi
    done
  fi
  if [[ "$horizontal" == true || $width -ge 76 ]]; then
    if [[ -n "$active_filter" ]]; then
      if (( width < 92 )); then
        line='W mode X actions | I/P/Y | B new E rename | Tab Arrows | C/M/D F N/T/Z R'
      else
        line='W mode X actions | I/P/Y | B new E rename | Tab Arrows | C/M/D F N/T/Z S R | Esc clear Q'
      fi
    elif (( width < 92 )); then
      line='W mode X actions | I/P/Y | B new E rename | C/M/D F | Space A/U/V | N/T/Z R'
    else
      line='W mode X actions | I/P/Y | B new E rename | C/M/D F | Space A/U/V | N/T/Z S R | Q/Esc'
    fi
    dual_panel_footer_line "$width" "$line" "$transfer_status"
  else
    shortcut_rows=2
    if [[ -n "$active_filter" ]]; then
      if (( width >= 53 )); then
        line='W mode X actions | I/P/Y | Tab Arrows Enter Back'
      else
        line='W mode X actions | I/P/Y | Tab'
      fi
    elif (( width >= 53 )); then
      line='W mode X actions | I/P/Y | Tab Arrows | Space A/U/V'
    else
      line='W mode X actions | I/P/Y | Tab A/U/V'
    fi
    dual_panel_footer_line "$width" "$line" ''
    if [[ -n "$active_filter" ]]; then
      if (( width >= 53 )); then
        line='B new dir E rename | C/M/D F | N/T/Z S R | Esc Q'
      else
        line='B new dir E rename | C/M/D F | Esc Q'
      fi
    elif (( width >= 53 )); then
      line='B new dir E rename | C/M/D F | N/T/Z S R Q/Esc'
    else
      line='B new dir E rename | C/M/D F | R Q'
    fi
    dual_panel_footer_line "$width" "$line" "$transfer_status"
  fi
  line="$local_error"
  [[ -n "$mfs_error" ]] && { [[ -n "$line" ]] && line+=' | '; line+="$mfs_error"; }
  [[ -n "$message" ]] && line="$message"
  if [[ "$horizontal" == true ]]; then
    status_slots=1
  else
    status_slots=$((rows-6-2*height-shortcut_rows))
    (( status_slots <= 2 )) || status_slots=2
    (( status_slots >= 1 )) || status_slots=1
  fi
  if [[ -n "$line" ]]; then
    status_lines=("$line")
    case "$transfer_status" in
      *'100%'|'DELETE done') status_color="$UI_SUCCESS" ;;
      Failed) status_color="$UI_ERROR" ;;
      'Move incomplete') status_color="$UI_WARNING" ;;
      *) status_color="$UI_WARNING" ;;
    esac
  else
    status_prefix="$active"
    if [[ "$active" == local ]]; then
      status_selected="$local_selected"; active_marks_label="$local_marks_label"
    else status_selected="$mfs_selected"; active_marks_label="$mfs_marks_label"; fi
    dual_panel_status_lines status_lines "$status_prefix" "$status_selected" \
      "$active_filter" "$width" "$status_slots" "$active_marks_label"
    status_color="$muted"
  fi
  for ((status_index=0; status_index<status_slots; status_index++)); do
    printf -v line '%-*.*s' "$width" "$width" "${status_lines[$status_index]:-}"
    printf '%s%s%s\n' "$status_color" "$line" "$reset"
  done
}

dual_panel_render_progress() {
  local prefix="$1" loaded="$2" total="$3" phase="${4:-loaded}"
  local rows=24 cols=80 height frame message panel
  local render_local_selected="$local_selected" render_local_offset="$local_offset"
  local render_mfs_selected="$mfs_selected" render_mfs_offset="$mfs_offset"

  read -r rows cols < <(stty size 2>/dev/null) || { rows=24; cols=80; }
  [[ "$rows" =~ ^[0-9]+$ ]] || rows=24
  [[ "$cols" =~ ^[0-9]+$ ]] || cols=80
  (( rows >= 1 )) || rows=24
  (( cols >= 1 )) || cols=80
  if (( cols >= 82 )); then height=$((rows-5)); else height=$(((rows-9)/2)); fi
  (( height > 1 )) || height=1

  case "$phase" in
    waiting|querying) message='Waiting for MFS response...' ;;
    projecting) message='Preparing MFS listing...' ;;
    copying) message='Copying selected entry...' ;;
    moving) message='Moving selected entry...' ;;
    deleting) message='Deleting current batch entry; Q/Esc stops after it finishes.' ;;
    *)
      panel=$(dual_panel_label "$prefix")
      if (( total == 0 )); then
        message="$panel directory is empty."
      else
        message="Loading $panel: $loaded/$total"
      fi ;;
  esac
  if [[ -n "${DUAL_PANEL_BATCH_PROGRESS:-}" ]]; then
    message="$DUAL_PANEL_BATCH_PROGRESS | $message"
  fi

  if [[ "$active" == local ]]; then
    if (( render_local_offset >= ${#local_names[@]} )); then render_local_offset=0; fi
    if (( render_local_selected >= ${#local_names[@]} )); then render_local_selected=-1; fi
    if (( render_local_selected >= 0 )); then
      (( render_local_selected >= render_local_offset )) || render_local_offset=$render_local_selected
      (( render_local_selected < render_local_offset+height )) ||
        render_local_offset=$((render_local_selected-height+1))
    fi
  else
    if (( render_mfs_offset >= ${#mfs_names[@]} )); then render_mfs_offset=0; fi
    if (( render_mfs_selected >= ${#mfs_names[@]} )); then render_mfs_selected=-1; fi
    if (( render_mfs_selected >= 0 )); then
      (( render_mfs_selected >= render_mfs_offset )) || render_mfs_offset=$render_mfs_selected
      (( render_mfs_selected < render_mfs_offset+height )) ||
        render_mfs_offset=$((render_mfs_selected-height+1))
    fi
  fi

  frame=$(dual_panel_frame "$rows" "$cols" "$active" "$local_dir" "$mfs_dir" \
    "$render_local_selected" "$render_local_offset" \
    "$render_mfs_selected" "$render_mfs_offset" \
    "$local_error" "$mfs_error" "$message" \
    "$local_sort_key" "$local_sort_order" "$mfs_sort_key" "$mfs_sort_order" \
    "${DUAL_PANEL_TRANSFER_STATUS:-}" "${local_filter:-}" "${mfs_filter:-}")
  ui_render_frame "$frame" "$rows:$cols"
}

dual_panel_confirm_move() {
  local description="$1" answer=''
  local rows=24 cols=80
  read -r rows cols < <(stty size 2>/dev/null) || :
  [[ "$rows" =~ ^[0-9]+$ ]] || rows=24
  if [[ -n "$terminal_state" ]]; then stty "$terminal_state" 2>/dev/null || :; fi
  printf '\033[%d;1H\033[2K\033[?25h' "$rows"
  read -r -p "Move $description? [y/N]: " answer || answer=''
  if [[ -n "$terminal_state" ]]; then stty -echo -icanon 2>/dev/null || :; fi
  printf '\033[?25l'
  UI_SCREEN_GEOMETRY=''
  ui_is_yes "$answer"
}

dual_panel_prompt_filter() {
  local backend="$1" current_filter="$2" answer rows=24
  backend=$(dual_panel_label "$backend")
  if [[ -n "$terminal_state" ]]; then stty "$terminal_state" 2>/dev/null || :; fi
  read -r rows _ < <(stty size 2>/dev/null) || :
  [[ "$rows" =~ ^[0-9]+$ ]] || rows=24
  printf '\033[%d;1H\033[2K\033[?25h' "$rows"
  printf -v answer '%q' "$current_filter"
  read -r -p "Filter $backend (partial, case-insensitive; Enter clears; current: $answer): " \
    DUAL_PANEL_SEARCH_QUERY || DUAL_PANEL_SEARCH_QUERY=''
  if [[ -n "$terminal_state" ]]; then stty -echo -icanon 2>/dev/null || :; fi
  printf '\033[?25l'
  UI_SCREEN_GEOMETRY=''
}

dual_panel_prompt_name() {
  local prompt="$1" rows=24
  NEW_ENTRY_NAME=''
  if [[ "${terminal_started:-false}" == true ]]; then
    if [[ -n "$terminal_state" ]]; then stty "$terminal_state" 2>/dev/null || :; fi
    read -r rows _ < <(stty size 2>/dev/null) || :
    [[ "$rows" =~ ^[1-9][0-9]*$ ]] || rows=24
    printf '\033[%d;1H\033[2K\033[?25h' "$rows"
  fi
  printf '%s (Enter to cancel): ' "$prompt"
  IFS= read -r NEW_ENTRY_NAME || NEW_ENTRY_NAME=''
  if [[ "${terminal_started:-false}" == true ]]; then
    if [[ -n "$terminal_state" ]]; then stty -echo -icanon 2>/dev/null || :; fi
    printf '\033[?25l'
    UI_SCREEN_GEOMETRY=''
  fi
  [[ -n "$NEW_ENTRY_NAME" ]]
}

dual_panel_confirm_delete() {
  local backend="$1" name="$2" type="$3" local_dir="$4" mfs_dir="$5"
  local answer='' target prompt rows=24
  if [[ "$backend" == local && "${DUAL_PANEL_MODE:-local}" == mfs ]]; then
    backend=mfs
    mfs_dir="$local_dir"
  fi
  if [[ "$backend" == local ]]; then
    dual_panel_child_path target "$local_dir" "$name"
    case "$type" in
      0) prompt="Delete Local file $(printf '%q' "$target")? [y/N]: " ;;
      1) prompt="Recursively delete Local folder $(printf '%q' "$target")? [y/N]: " ;;
      2) prompt="Remove Local symlink $(printf '%q' "$target") (link only; target untouched)? [y/N]: " ;;
      *) return 1 ;;
    esac
  elif [[ "$backend" == mfs ]]; then
    dual_panel_child_path target "$mfs_dir" "$name"
    if [[ "$type" == 1 ]]; then
      prompt="Recursively remove MFS folder $(printf '%q' "$target")? MFS references only; no immediate space release or GC. [y/N]: "
    elif [[ "$type" == 0 ]]; then
      prompt="Remove MFS file $(printf '%q' "$target")? MFS reference only; no immediate space release or GC. [y/N]: "
    else
      return 1
    fi
  else
    return 1
  fi
  read -r rows _ < <(stty size 2>/dev/null) || :
  [[ "$rows" =~ ^[0-9]+$ ]] || rows=24
  if [[ -n "${terminal_state:-}" ]]; then stty "$terminal_state" 2>/dev/null || :; fi
  if [[ -n "${terminal_started:-}" && "$terminal_started" == true ]]; then
    printf '\033[%d;1H\033[2K\033[?25h' "$rows"
  fi
  read -r -p "$prompt" answer || answer=''
  if [[ -n "${terminal_state:-}" && -n "${terminal_started:-}" &&
        "$terminal_started" == true ]]; then
    stty -echo -icanon 2>/dev/null || :
    printf '\033[?25l'
    UI_SCREEN_GEOMETRY=''
  fi
  ui_is_yes "$answer"
}

dual_panel_run_transfer() {
  local action="$1" backend="$2" name="$3" type="$4"
  local local_dir="$5" mfs_dir="$6" active="$7"
  local tmp_dir worker_pid current_status previous_status='' worker_status
  tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/ipfs-http-transfer.XXXXXXXX") || return 1
  DUAL_PANEL_TRANSFER_PROGRESS_FILE="$tmp_dir/progress"
  DUAL_PANEL_TRANSFER_TMP_DIR="$tmp_dir"
  if [[ "$action" == mv ]]; then DUAL_PANEL_TRANSFER_STATUS='MOVE...'
  elif [[ "$action" == rm ]]; then DUAL_PANEL_TRANSFER_STATUS='DELETE...'
  else DUAL_PANEL_TRANSFER_STATUS='COPY...'; fi
  printf '%s\n' "$DUAL_PANEL_TRANSFER_STATUS" > "$DUAL_PANEL_TRANSFER_PROGRESS_FILE"
  if [[ "$action" == rm ]]; then
    dual_panel_render_progress "$active" 0 0 deleting
  else dual_panel_render_progress "$active" 0 0 copying; fi

  (
    if [[ "$action" == rm ]]; then
      if dual_panel_delete_entry "$backend" "$name" "$type" \
          "$local_dir" "$mfs_dir" true; then worker_status=0
      else worker_status=$?; fi
      DUAL_PANEL_TRANSFER_MESSAGE="$DUAL_PANEL_DELETE_MESSAGE"
      DUAL_PANEL_TRANSFER_CHANGED="$DUAL_PANEL_DELETE_CHANGED"
    elif dual_panel_transfer_entry "$action" "$backend" "$name" "$type" \
      "$local_dir" "$mfs_dir"; then
      worker_status=0
    else
      worker_status=$?
    fi
    printf '%s\n' "$worker_status" > "$tmp_dir/status"
    printf '%s\n' "$DUAL_PANEL_TRANSFER_MESSAGE" > "$tmp_dir/message"
    printf '%s\n' "$DUAL_PANEL_TRANSFER_CHANGED" > "$tmp_dir/changed"
    : > "$tmp_dir/done"
  ) > "$tmp_dir/worker.stdout" 2> "$tmp_dir/worker.stderr" &
  worker_pid=$!
  DUAL_PANEL_TRANSFER_JOB_PID="$worker_pid"

  while [[ ! -f "$tmp_dir/done" ]] && kill -0 "$worker_pid" 2>/dev/null; do
    current_status=$(<"$DUAL_PANEL_TRANSFER_PROGRESS_FILE")
    if [[ "$current_status" != "$previous_status" ]]; then
      DUAL_PANEL_TRANSFER_STATUS="$current_status"
      if [[ "$action" == rm ]]; then
        dual_panel_render_progress "$active" 0 0 deleting
      else dual_panel_render_progress "$active" 0 0 copying; fi
      previous_status="$current_status"
    fi
    if dual_panel_read_key 0.05; then
      if [[ "${DUAL_PANEL_BATCH_ACTIVE:-false}" == true ]]; then
        case "$MFS_KEY" in q|escape) DUAL_PANEL_BATCH_CANCEL_REQUESTED=true ;; esac
      else
        case "$MFS_KEY" in
          b|c|d|e|m|x) : ;; # Never replay action hotkeys after the current one.
          *) pending_keys+=("$MFS_KEY") ;;
        esac
      fi
    fi
  done
  wait "$worker_pid" 2>/dev/null || :
  if [[ -f "$tmp_dir/done" ]]; then
    worker_status=$(<"$tmp_dir/status")
    DUAL_PANEL_TRANSFER_MESSAGE=$(<"$tmp_dir/message")
    DUAL_PANEL_TRANSFER_CHANGED=$(<"$tmp_dir/changed")
    if (( worker_status != 0 )) && [[ -s "$tmp_dir/worker.stderr" ]]; then
      local diagnostic
      diagnostic=$(tail -n 1 "$tmp_dir/worker.stderr" | LC_ALL=C tr -cd '[:print:]')
      [[ -z "$diagnostic" ]] || DUAL_PANEL_TRANSFER_MESSAGE+=" $diagnostic"
    fi
  else
    worker_status=1
    DUAL_PANEL_TRANSFER_MESSAGE='The transfer was interrupted; refresh both panels to check the result.'
    DUAL_PANEL_TRANSFER_CHANGED=false
  fi
  if [[ "$DUAL_PANEL_TRANSFER_CHANGED" == true ]]; then
    if [[ "$worker_status" == 2 ]]; then
      DUAL_PANEL_TRANSFER_STATUS='Move incomplete'
    elif [[ "$action" == mv ]]; then
      DUAL_PANEL_TRANSFER_STATUS='MOVE 100%'
    else
      DUAL_PANEL_TRANSFER_STATUS='COPY 100%'
    fi
  elif (( worker_status == 0 )); then
    DUAL_PANEL_TRANSFER_STATUS='COPY 100%'
  else
    DUAL_PANEL_TRANSFER_STATUS='Failed'
  fi
  if [[ "$action" == rm && "$worker_status" == 0 ]]; then
    DUAL_PANEL_TRANSFER_STATUS='DELETE done'
  fi
  rm -rf -- "$tmp_dir"
  DUAL_PANEL_TRANSFER_JOB_PID=''
  DUAL_PANEL_TRANSFER_PROGRESS_FILE=''
  DUAL_PANEL_TRANSFER_TMP_DIR=''
  return "$worker_status"
}

navegar_dos_pane_terminal() (
  local local_dir mfs_dir="${2:-/}" DUAL_PANEL_MODE=local
  local -a local_mode_paths=() mfs_mode_paths=()
  local provider
  local active=local local_refresh=true mfs_refresh=true
  local local_selected=0 local_offset=0 mfs_selected=0 mfs_offset=0
  local local_filter='' mfs_filter='' local_filter_dir='' mfs_filter_dir=''
  local local_filter_restore_name='' mfs_filter_restore_name='' filter_selected_name=''
  local active_filter='' filter_count DUAL_PANEL_SEARCH_QUERY=''
  local local_sort_key=default local_sort_order=asc
  local mfs_sort_key=default mfs_sort_order=asc
  local local_restore_name='' mfs_restore_name=''
  local local_error='' mfs_error='' message='' rows cols height selected count key
  local backend prefix current_dir previous_dir selected_index selected_offset previous_offset target sort_key sort_order
  local previous_restore_name
  local transfer_name transfer_type transfer_description transfer_action
  local delete_name delete_type delete_backend
  local NEW_ENTRY_NAME edit_name edit_type prompt
  local inspect_path inspect_status
  local DUAL_PANEL_TRANSFER_MESSAGE='' DUAL_PANEL_TRANSFER_CHANGED=false DUAL_PANEL_TRANSFER_STATUS=''
  local DUAL_PANEL_BATCH_SUMMARY=''
  local DUAL_PANEL_DELETE_MESSAGE='' DUAL_PANEL_DELETE_CHANGED=false
  local DUAL_PANEL_TRANSFER_JOB_PID='' DUAL_PANEL_TRANSFER_PROGRESS_FILE='' DUAL_PANEL_TRANSFER_TMP_DIR=''
  local status frame terminal_state='' terminal_started=false
  local DUAL_PANEL_MFS_JOB_PID='' DUAL_PANEL_MFS_LISTING_FILE='' DUAL_PANEL_MFS_ROWS_FILE=''
  local DUAL_PANEL_MFS_PHASE_FILE='' DUAL_PANEL_MFS_TIMING_FILE=''
  local mfs_timing_report=''
  local large_mfs_directory_seen=false normal_exit=false
  local pending_key_index=0
  local local_listing=''
  local mfs_listing=''
  local -a local_names=() local_types=() local_sizes=()
  local -a mfs_names=() mfs_types=() mfs_sizes=()
  local -a local_all_names=() local_all_types=() local_all_sizes=()
  local -a mfs_all_names=() mfs_all_types=() mfs_all_sizes=()
  local -a local_marks=() local_mark_types=() mfs_marks=() mfs_mark_types=()
  local -a pending_keys=()
  local_dir=$(dual_panel_resolve_local_dir "${1:-}")
  command -v jq >/dev/null || { echo '[ERROR] jq is required.' >&2; return 1; }
  ui_theme_init
  local reset="$UI_RESET" title_color="$UI_TITLE" muted="$UI_MUTED"
  local folder="$UI_ACCENT" selected_color="$UI_SELECTED"
  local -a UI_SCREEN_LINES=()
  local UI_SCREEN_GEOMETRY=''
  terminal_state=$(stty -g 2>/dev/null) || terminal_state=''
  trap 'if [[ -n "$DUAL_PANEL_MFS_JOB_PID" ]]; then
      kill "$DUAL_PANEL_MFS_JOB_PID" 2>/dev/null || :
      wait "$DUAL_PANEL_MFS_JOB_PID" 2>/dev/null || :
    fi
    if [[ -n "$DUAL_PANEL_TRANSFER_JOB_PID" ]]; then
      kill "$DUAL_PANEL_TRANSFER_JOB_PID" 2>/dev/null || :
      wait "$DUAL_PANEL_TRANSFER_JOB_PID" 2>/dev/null || :
    fi
    [[ -z "$DUAL_PANEL_MFS_LISTING_FILE" ]] || rm -f -- "$DUAL_PANEL_MFS_LISTING_FILE"
    [[ -z "$DUAL_PANEL_MFS_ROWS_FILE" ]] || rm -f -- "$DUAL_PANEL_MFS_ROWS_FILE"
    [[ -z "$DUAL_PANEL_MFS_PHASE_FILE" ]] || rm -f -- "$DUAL_PANEL_MFS_PHASE_FILE"
    [[ -z "$DUAL_PANEL_MFS_TIMING_FILE" ]] || rm -f -- "$DUAL_PANEL_MFS_TIMING_FILE"
    [[ -z "$DUAL_PANEL_TRANSFER_TMP_DIR" ]] || rm -rf -- "$DUAL_PANEL_TRANSFER_TMP_DIR"
    if [[ -n "$terminal_state" ]]; then stty "$terminal_state" 2>/dev/null || :; fi
    if [[ "$terminal_started" == true ]]; then printf "\033[0m\033[?25h\033[?1049l"; fi
    if [[ "$normal_exit" == true && "$large_mfs_directory_seen" == true ]]; then
      printf "\n[INFO] An MFS folder with 1,000+ entries was listed. Large MFS folders can take longer to load over RPC.\n" >&2
      if [[ -t 0 ]]; then
        read -r -p "Press Enter to continue..." _ || :
      fi
    fi
    if [[ "${MFS_DEBUG_TIMING:-0}" == 1 && -n "$mfs_timing_report" ]]; then
      printf '%s' "$mfs_timing_report" >&2
    fi' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  if [[ -n "$terminal_state" ]]; then
    stty -echo -icanon 2>/dev/null || return 1
  fi
  terminal_started=true
  printf '\033[?1049h\033[?25l'
  while true; do
    if [[ "$local_refresh" == true ]]; then
      filter_selected_name=''
      if (( local_selected >= 0 && local_selected < ${#local_names[@]} )); then
        filter_selected_name="${local_names[$local_selected]}"
      fi
      if [[ "$local_filter_dir" != "$local_dir" ]]; then
        filter_selected_name=''
        local_filter_restore_name=''
      fi
      if dual_panel_load local "$local_dir" local "$local_sort_key" "$local_sort_order" \
        dual_panel_render_progress true mfs_timing_report; then
        local_error=''
        local_filter_dir="$local_dir"
        dual_panel_snapshot_filter local "$local_filter" "$filter_selected_name"
        dual_panel_prune_marks local
        if [[ -n "$local_restore_name" ]]; then
          local_selected=$(dual_panel_index_of local "$local_restore_name") || local_selected=0
          local_restore_name=''
        fi
      else local_error="Cannot read left directory: $(printf '%q' "$local_dir")"; fi
      (( local_selected < ${#local_names[@]} )) || local_selected=$((${#local_names[@]}-1))
      (( local_selected >= 0 )) || local_selected=0
      local_refresh=false
    fi
    if [[ "$mfs_refresh" == true ]]; then
      filter_selected_name=''
      if (( mfs_selected >= 0 && mfs_selected < ${#mfs_names[@]} )); then
        filter_selected_name="${mfs_names[$mfs_selected]}"
      fi
      if [[ "$mfs_filter_dir" != "$mfs_dir" ]]; then
        filter_selected_name=''
        mfs_filter_restore_name=''
      fi
      if dual_panel_load mfs "$mfs_dir" mfs "$mfs_sort_key" "$mfs_sort_order" \
        dual_panel_render_progress true mfs_timing_report; then
        mfs_error=''
        mfs_filter_dir="$mfs_dir"
        dual_panel_snapshot_filter mfs "$mfs_filter" "$filter_selected_name"
        dual_panel_prune_marks mfs
        count=${#mfs_all_names[@]}
        [[ "$mfs_dir" == / ]] || count=$((count-1))
        (( count < 1000 )) || large_mfs_directory_seen=true
        if [[ -n "$mfs_restore_name" ]]; then
          mfs_selected=$(dual_panel_index_of mfs "$mfs_restore_name") || mfs_selected=0
          mfs_restore_name=''
        fi
      else mfs_error="Cannot list MFS path: $(printf '%q' "$mfs_dir"); Select the right pane and press R to retry"; fi
      (( mfs_selected < ${#mfs_names[@]} )) || mfs_selected=$((${#mfs_names[@]}-1))
      (( mfs_selected >= 0 )) || mfs_selected=0
      mfs_refresh=false
    fi
    rows=24; cols=80
    read -r rows cols < <(stty size 2>/dev/null) || { rows=24; cols=80; }
    [[ "$rows" =~ ^[0-9]+$ ]] || rows=24
    [[ "$cols" =~ ^[0-9]+$ ]] || cols=80
    (( rows >= 1 )) || rows=24
    (( cols >= 1 )) || cols=80
    if (( cols >= 82 )); then height=$((rows-5)); else height=$(((rows-9)/2)); fi
    (( height > 1 )) || height=1
    if [[ "$active" == local ]]; then
      (( local_selected >= local_offset )) || local_offset=$local_selected
      (( local_selected < local_offset+height )) || local_offset=$((local_selected-height+1))
    else
      (( mfs_selected >= mfs_offset )) || mfs_offset=$mfs_selected
      (( mfs_selected < mfs_offset+height )) || mfs_offset=$((mfs_selected-height+1))
    fi
    frame=$(dual_panel_frame "$rows" "$cols" "$active" "$local_dir" "$mfs_dir" \
      "$local_selected" "$local_offset" "$mfs_selected" "$mfs_offset" \
      "$local_error" "$mfs_error" "${message:-$DUAL_PANEL_BATCH_SUMMARY}" \
      "$local_sort_key" "$local_sort_order" "$mfs_sort_key" "$mfs_sort_order" "$DUAL_PANEL_TRANSFER_STATUS" \
      "$local_filter" "$mfs_filter")
    ui_render_frame "$frame" "$rows:$cols"
    message=''
    if (( pending_key_index < ${#pending_keys[@]} )); then
      key="${pending_keys[$pending_key_index]}"
      pending_key_index=$((pending_key_index+1))
      if (( pending_key_index >= ${#pending_keys[@]} )); then
        pending_keys=(); pending_key_index=0
      fi
    else
      if dual_panel_read_key; then key="$MFS_KEY"
      else
        status=$?
        (( status > 128 )) || return 0
        continue
      fi
    fi
    DUAL_PANEL_TRANSFER_STATUS=''
    DUAL_PANEL_BATCH_SUMMARY=''
    if [[ "$DUAL_PANEL_MODE" == mfs ]]; then
      local -n active_error="${active}_error"
      case "$key" in
        b|d|e|i|p|x|y)
          if [[ -n "$active_error" ]]; then message='Refresh the active pane before acting.'; continue; fi ;;
        c|m)
          if [[ -n "$local_error$mfs_error" ]]; then message='Refresh both MFS panes before transferring.'; continue; fi ;;
      esac
    fi
    local -n action_marks="${active}_marks"
    if [[ "$key" == c || "$key" == m || "$key" == d ]] &&
       (( ${#action_marks[@]} > 0 )); then
      case "$key" in c) transfer_action=cp ;; m) transfer_action=mv ;; d) transfer_action=rm ;; esac
      dual_panel_run_batch "$transfer_action" "$active" || :
      continue
    fi
    case "$key" in
      w)
        dual_panel_switch_mode
        local_refresh=true; mfs_refresh=true
        local_selected=0; local_offset=0; mfs_selected=0; mfs_offset=0
        local_filter=''; mfs_filter=''; local_filter_dir=''; mfs_filter_dir=''
        local_restore_name=''; mfs_restore_name=''
        local_filter_restore_name=''; mfs_filter_restore_name=''
        local_error=''; mfs_error=''
        local_names=(); local_types=(); local_sizes=(); local_listing=''
        mfs_names=(); mfs_types=(); mfs_sizes=(); mfs_listing=''
        local_all_names=(); local_all_types=(); local_all_sizes=()
        mfs_all_names=(); mfs_all_types=(); mfs_all_sizes=()
        local_marks=(); local_mark_types=(); mfs_marks=(); mfs_mark_types=()
        pending_keys=(); pending_key_index=0
        UI_SCREEN_GEOMETRY=''
        continue ;;
      ' ')
        if [[ "$active" == local ]]; then
          dual_panel_mark_entry local "${local_names[$local_selected]:-}" \
            "${local_types[$local_selected]:-}" || message='Parent rows and unsupported types cannot be marked.'
        else
          dual_panel_mark_entry mfs "${mfs_names[$mfs_selected]:-}" \
            "${mfs_types[$mfs_selected]:-}" || message='Parent rows and unsupported types cannot be marked.'
        fi
        continue ;;
      a) dual_panel_mark_visible "$active" add; continue ;;
      v) dual_panel_mark_visible "$active" toggle; continue ;;
      u)
        if [[ "$active" == local ]]; then local_marks=(); local_mark_types=()
        else mfs_marks=(); mfs_mark_types=(); fi
        continue ;;
      q) normal_exit=true; return 0 ;;
      escape)
        if [[ "$active" == local && -n "$local_filter" ]]; then
          local_filter=''
          dual_panel_apply_filter local ''
          message='Local filter cleared.'
          continue
        elif [[ "$active" == mfs && -n "$mfs_filter" ]]; then
          mfs_filter=''
          dual_panel_apply_filter mfs ''
          message='MFS filter cleared.'
          continue
        fi
        normal_exit=true; return 0 ;;
      $'\t') [[ "$active" == local ]] && active=mfs || active=local; continue ;;
      f)
        if [[ "$active" == local ]]; then
          dual_panel_prompt_filter local "$local_filter"
          local_filter="$DUAL_PANEL_SEARCH_QUERY"
          dual_panel_apply_filter local "$local_filter"
          filter_count=$(dual_panel_filter_match_count local)
          if [[ -z "$local_filter" ]]; then message='Local filter cleared.'
          elif (( filter_count == 0 )); then message='No Local entries match the filter.'
          else message="Local filter: $(printf '%q' "$local_filter") ($filter_count matches)."; fi
        else
          dual_panel_prompt_filter mfs "$mfs_filter"
          mfs_filter="$DUAL_PANEL_SEARCH_QUERY"
          dual_panel_apply_filter mfs "$mfs_filter"
          filter_count=$(dual_panel_filter_match_count mfs)
          if [[ -z "$mfs_filter" ]]; then message='MFS filter cleared.'
          elif (( filter_count == 0 )); then message='No MFS entries match the filter.'
          else message="MFS filter: $(printf '%q' "$mfs_filter") ($filter_count matches)."; fi
        fi
        UI_SCREEN_GEOMETRY=''
        continue ;;
      r|l)
        [[ "$active" == local ]] && local_refresh=true || mfs_refresh=true
        continue ;;
      i|p|x|y)
        local -n inspect_dir="${active}_dir" inspect_names="${active}_names"
        local -n inspect_types="${active}_types" inspect_selected="${active}_selected"
        edit_name="${inspect_names[$inspect_selected]:-}"
        edit_type="${inspect_types[$inspect_selected]:-}"
        if [[ -z "$edit_name" || ( "$edit_type" != 0 && "$edit_type" != 1 ) ]]; then
          message='Select a file or folder first.'
          continue
        fi
        dual_panel_child_path inspect_path "$inspect_dir" "$edit_name"
        provider=$(dual_panel_provider "$active")
        case "$key" in
          x)
            if [[ "$provider" != mfs ]]; then message='Select an MFS entry for actions.'; continue; fi
            explorer_mfs_actions "$inspect_path" "$edit_type" "$active" "$inspect_dir" || :
            local_refresh=true; mfs_refresh=true ;;
          i) UI_RESULT_NESTED=1 ui_show_result 'Entry details' "explorer_${provider}_details" "$inspect_path" || : ;;
          p)
            if [[ "$edit_type" != 0 ]]; then message='Select a regular file to preview.'; continue; fi
            UI_RESULT_NESTED=1 ui_show_result 'Text preview' explorer_preview "$provider" "$inspect_path" || : ;;
          y)
            if [[ "$provider" != mfs ]]; then message='Select an MFS item to copy its CID.'; continue; fi
            inspect_status=0
            explorer_copy_cid "$inspect_path" "$edit_type" 2>/dev/null || inspect_status=$?
            case "$inspect_status" in
              0) message='CID copied to the clipboard.' ;;
              3) message='Select Y to open the manual CID view again.' ;;
              *) message='Could not read the CID.' ;;
            esac ;;
        esac
        printf '\033[?25l'
        UI_SCREEN_GEOMETRY=''
        continue ;;
      b|e)
        local -n edit_dir="${active}_dir" edit_refresh="${active}_refresh"
        local -n edit_names="${active}_names" edit_types="${active}_types" edit_selected="${active}_selected"
        local -n edit_restore="${active}_restore_name" edit_error="${active}_error"
        if [[ -n "$edit_error" ]]; then
          message='Refresh the active panel before editing entries.'
          continue
        fi
        provider=$(dual_panel_provider "$active")
        if [[ "$key" == b ]]; then
          printf -v prompt 'New folder in %s %q' "$provider" "$edit_dir"
        else
          edit_name="${edit_names[$edit_selected]:-}"
          edit_type="${edit_types[$edit_selected]:-}"
          if [[ -z "$edit_name" || ( "$edit_type" != 0 && "$edit_type" != 1 ) ]]; then
            message='Select a file or folder to rename.'
            continue
          fi
          printf -v prompt 'Rename %q in %s' "$edit_name" "$provider"
        fi
        if ! dual_panel_prompt_name "$prompt"; then
          message='Cancelled.'
          continue
        fi
        edit_refresh=true
        if [[ "$DUAL_PANEL_MODE" == mfs ]]; then local_refresh=true; mfs_refresh=true; fi
        if [[ "$key" == b ]]; then
          if dual_panel_create_folder "$provider" "$edit_dir" "$NEW_ENTRY_NAME"; then
            edit_restore="$NEW_ENTRY_NAME"
          fi
        elif dual_panel_rename_entry "$provider" "$edit_dir" "$edit_name" "$edit_type" "$NEW_ENTRY_NAME"; then
          if dual_panel_mark_index "$active" "$edit_name" >/dev/null; then
            dual_panel_unmark "$active" "$edit_name"
            dual_panel_mark_entry "$active" "$NEW_ENTRY_NAME" "$edit_type" add
          fi
          edit_restore="$NEW_ENTRY_NAME"
        fi
        continue ;;
      n|t|z)
        case "$key" in n) sort_key=name ;; t) sort_key=type ;; z) sort_key=size ;; esac
        if [[ "$active" == local ]]; then
          filter_selected_name=''
          if (( local_selected >= 0 && local_selected < ${#local_names[@]} )); then
            filter_selected_name="${local_names[$local_selected]}"
          fi
          local_sort_key="$sort_key"; local_sort_order=asc
          dual_panel_apply_sort local "$local_dir" "$local_sort_key" "$local_sort_order" || {
            message='Could not sort the local panel.'; continue;
          }
          dual_panel_snapshot_filter local "$local_filter" "$filter_selected_name"
        else
          filter_selected_name=''
          if (( mfs_selected >= 0 && mfs_selected < ${#mfs_names[@]} )); then
            filter_selected_name="${mfs_names[$mfs_selected]}"
          fi
          mfs_sort_key="$sort_key"; mfs_sort_order=asc
          dual_panel_apply_sort mfs "$mfs_dir" "$mfs_sort_key" "$mfs_sort_order" || {
            message='Could not sort the MFS panel.'; continue;
          }
          dual_panel_snapshot_filter mfs "$mfs_filter" "$filter_selected_name"
        fi
        continue ;;
      s)
        if [[ "$active" == local ]]; then
          if [[ "$local_sort_key" == default ]]; then
            message='Choose n, t or z before reversing the sort.'
            continue
          fi
          filter_selected_name=''
          if (( local_selected >= 0 && local_selected < ${#local_names[@]} )); then
            filter_selected_name="${local_names[$local_selected]}"
          fi
          [[ "$local_sort_order" == asc ]] && local_sort_order=desc || local_sort_order=asc
          dual_panel_apply_sort local "$local_dir" "$local_sort_key" "$local_sort_order" || {
            message='Could not sort the local panel.'; continue;
          }
          dual_panel_snapshot_filter local "$local_filter" "$filter_selected_name"
        else
          if [[ "$mfs_sort_key" == default ]]; then
            message='Choose n, t or z before reversing the sort.'
            continue
          fi
          filter_selected_name=''
          if (( mfs_selected >= 0 && mfs_selected < ${#mfs_names[@]} )); then
            filter_selected_name="${mfs_names[$mfs_selected]}"
          fi
          [[ "$mfs_sort_order" == asc ]] && mfs_sort_order=desc || mfs_sort_order=asc
          dual_panel_apply_sort mfs "$mfs_dir" "$mfs_sort_key" "$mfs_sort_order" || {
            message='Could not sort the MFS panel.'; continue;
          }
          dual_panel_snapshot_filter mfs "$mfs_filter" "$filter_selected_name"
        fi
        continue ;;
      up|k|down|j|home|end|pageup|pagedown)
        if [[ "$active" == local ]]; then
          selected_index=$local_selected; count=${#local_names[@]}
        else
          selected_index=$mfs_selected; count=${#mfs_names[@]}
        fi
        case "$key" in
          up|k) (( selected_index > 0 )) && selected_index=$((selected_index-1)) ;;
          down|j) (( selected_index+1 < count )) && selected_index=$((selected_index+1)) ;;
          home) selected_index=0 ;;
          end) selected_index=$((count-1)); (( selected_index >= 0 )) || selected_index=0 ;;
          pageup) selected_index=$((selected_index-height)); (( selected_index >= 0 )) || selected_index=0 ;;
          pagedown) selected_index=$((selected_index+height)); (( selected_index < count )) || selected_index=$((count-1)); (( selected_index >= 0 )) || selected_index=0 ;;
        esac
        if [[ "$active" == local ]]; then local_selected=$selected_index
        else mfs_selected=$selected_index; fi
        continue ;;
      parent|enter)
        if [[ "$active" == local ]]; then
          backend=local; prefix=local; current_dir="$local_dir"; selected_index=$local_selected
          sort_key="$local_sort_key"; sort_order="$local_sort_order"
          previous_restore_name="$local_restore_name"
        else
          backend=mfs; prefix=mfs; current_dir="$mfs_dir"; selected_index=$mfs_selected
          sort_key="$mfs_sort_key"; sort_order="$mfs_sort_order"
          previous_restore_name="$mfs_restore_name"
        fi
        if [[ "$key" == parent ]]; then
          [[ "$current_dir" != / ]] || continue
          target="${current_dir%/*}"; target="${target:-/}"
          if [[ "$backend" == local ]]; then local_restore_name="${current_dir##*/}"
          else mfs_restore_name="${current_dir##*/}"; fi
        elif [[ "$backend" == local ]]; then
          (( selected_index < ${#local_names[@]} )) || { message='Select a directory to open.'; continue; }
          if [[ "${local_types[$selected_index]}" == 3 ]]; then
            target="${current_dir%/*}"; target="${target:-/}"
            local_restore_name="${current_dir##*/}"
          else
            [[ "${local_types[$selected_index]}" == 1 ]] || { message='Read-only preview: files and links are not opened.'; continue; }
            target="${current_dir%/}/${local_names[$selected_index]}"
            [[ "$current_dir" == / ]] && target="/${local_names[$selected_index]}"
          fi
        else
          (( selected_index < ${#mfs_names[@]} )) || { message='Select a directory to open.'; continue; }
          if [[ "${mfs_types[$selected_index]}" == 3 ]]; then
            target="${current_dir%/*}"; target="${target:-/}"
            mfs_restore_name="${current_dir##*/}"
          else
            [[ "${mfs_types[$selected_index]}" == 1 ]] || { message='Read-only preview: files are not opened.'; continue; }
            target="${current_dir%/}/${mfs_names[$selected_index]}"
            [[ "$current_dir" == / ]] && target="/${mfs_names[$selected_index]}"
          fi
        fi
        previous_dir="$current_dir"
        if [[ "$backend" == local ]]; then
          previous_offset=$local_offset
          local_dir="$target"; local_selected=0; local_offset=0
        else
          previous_offset=$mfs_offset
          mfs_dir="$target"; mfs_selected=0; mfs_offset=0
        fi
        if ! dual_panel_is_local "$backend"; then
          if dual_panel_load "$backend" "$target" "$prefix" "$sort_key" "$sort_order" \
            dual_panel_render_progress true mfs_timing_report; then
            status=0
          else status=$?; fi
        else
          if dual_panel_load "$backend" "$target" "$prefix" "$sort_key" "$sort_order" \
            dual_panel_render_progress; then
            status=0
          else status=$?; fi
        fi
        if (( status == 0 )); then
          if [[ "$backend" == local ]]; then
            local_error=''
            local_filter_dir="$local_dir"
            local_filter_restore_name=''
            local_marks=(); local_mark_types=()
            dual_panel_snapshot_filter local "$local_filter" ''
            if [[ -n "$local_restore_name" ]]; then
              local_selected=$(dual_panel_index_of local "$local_restore_name") || local_selected=0
              local_restore_name=''
            fi
          else
            mfs_error=''
            mfs_filter_dir="$mfs_dir"
            mfs_filter_restore_name=''
            mfs_marks=(); mfs_mark_types=()
            dual_panel_snapshot_filter mfs "$mfs_filter" ''
            count=${#mfs_all_names[@]}
            [[ "$mfs_dir" == / ]] || count=$((count-1))
            (( count < 1000 )) || large_mfs_directory_seen=true
            if [[ -n "$mfs_restore_name" ]]; then
              mfs_selected=$(dual_panel_index_of mfs "$mfs_restore_name") || mfs_selected=0
              mfs_restore_name=''
            fi
          fi
        else
          if [[ "$backend" == local ]]; then
            local_dir="$previous_dir"; local_selected=$selected_index; local_offset=$previous_offset
            local_restore_name="$previous_restore_name"
          else
            mfs_dir="$previous_dir"; mfs_selected=$selected_index; mfs_offset=$previous_offset
            mfs_restore_name="$previous_restore_name"
          fi
          message="Cannot open directory: $(printf '%q' "$target")"
        fi
        continue ;;
      d|D)
        if [[ "$active" == local ]]; then
          delete_backend=local; selected_index=$local_selected
          delete_name="${local_names[$selected_index]:-}"
          delete_type="${local_types[$selected_index]:-}"
        else
          delete_backend=mfs; selected_index=$mfs_selected
          delete_name="${mfs_names[$selected_index]:-}"
          delete_type="${mfs_types[$selected_index]:-}"
        fi
        if [[ -z "$delete_type" ]]; then
          message='Select an entry to delete.'
          continue
        fi
        if [[ "$delete_type" != 0 && "$delete_type" != 1 &&
              ! ( "$delete_backend" == local && "$delete_type" == 2 ) ]]; then
          message='Parent rows and unsupported entry types cannot be deleted.'
          continue
        fi
        if dual_panel_confirm_delete "$delete_backend" "$delete_name" "$delete_type" \
            "$local_dir" "$mfs_dir"; then
          dual_panel_run_transfer rm "$delete_backend" "$delete_name" "$delete_type" \
            "$local_dir" "$mfs_dir" "$active" || :
          message="$DUAL_PANEL_TRANSFER_MESSAGE"
          if [[ "$DUAL_PANEL_MODE" == mfs ]]; then local_refresh=true; mfs_refresh=true
          elif [[ "$delete_backend" == local ]]; then local_refresh=true
          else mfs_refresh=true; fi
          UI_SCREEN_GEOMETRY=''
        else
          message='Deletion cancelled.'
        fi
        continue ;;
      c|m)
        transfer_action=cp
        [[ "$key" == m ]] && transfer_action=mv
        if [[ "$active" == local ]]; then
          prefix=local; current_dir="$local_dir"; selected_index=$local_selected
          transfer_name="${local_names[$selected_index]:-}"
          transfer_type="${local_types[$selected_index]:-}"
          transfer_description="the selected Local entry $(printf '%q' "$transfer_name") to MFS"
        else
          prefix=mfs; current_dir="$mfs_dir"; selected_index=$mfs_selected
          transfer_name="${mfs_names[$selected_index]:-}"
          transfer_type="${mfs_types[$selected_index]:-}"
          transfer_description="the selected MFS entry $(printf '%q' "$transfer_name") to Local"
        fi
        if [[ -z "$transfer_type" ]]; then
          message='Select a file or directory first.'
          continue
        fi
        if [[ "$transfer_type" != 0 && "$transfer_type" != 1 ]]; then
          message='Parent rows and symbolic links cannot be copied or moved.'
          continue
        fi
        if [[ "$DUAL_PANEL_MODE" == mfs ]]; then
          local other_slot_dir="$local_dir"
          [[ "$prefix" != local ]] || other_slot_dir="$mfs_dir"
          printf -v transfer_description '%q from MFS %q to MFS %q' "$transfer_name" "$current_dir" "$other_slot_dir"
        fi
        if [[ "$transfer_action" == mv ]] && ! dual_panel_confirm_move "$transfer_description"; then
          message='Move cancelled.'
          continue
        fi
        dual_panel_run_transfer "$transfer_action" "$prefix" "$transfer_name" \
          "$transfer_type" "$local_dir" "$mfs_dir" "$active" || :
        message="$DUAL_PANEL_TRANSFER_MESSAGE"
        local_refresh=true; mfs_refresh=true
        UI_SCREEN_GEOMETRY=''
        continue ;;
    esac
  done
)

dual_panel_numeric() {
  local local_dir mfs_dir="${2:-/}" DUAL_PANEL_MODE=local provider
  local -a local_mode_paths=() mfs_mode_paths=()
  local local_listing='' mfs_listing='' panel choice extra entry name type dir listing i
  local local_filtered_listing='' mfs_filtered_listing=''
  local local_filter='' mfs_filter='' filter_count
  local action source_backend answer message='' large_mfs_directory_seen=false
  local recursive_confirmed NEW_ENTRY_NAME prompt
  local DUAL_PANEL_DELETE_MESSAGE='' DUAL_PANEL_DELETE_CHANGED=false
  local DUAL_PANEL_TRANSFER_MESSAGE='' DUAL_PANEL_TRANSFER_CHANGED=false
  local -a entries
  command -v jq >/dev/null || { echo '[ERROR] jq is required.' >&2; return 1; }
  local_dir=$(dual_panel_resolve_local_dir "${1:-}")
  while true; do
    local_filtered_listing=''
    mfs_filtered_listing=''
    printf '\n%s | Profile: %s\n' "$([[ "$DUAL_PANEL_MODE" == mfs ]] && printf 'MFS + MFS' || printf 'Local + MFS')" "${ACTIVE_PROFILE:-default}"
    printf '%s: %q\n' "$(dual_panel_label local)" "$local_dir"
    if local_listing=$(if dual_panel_is_local local; then dual_local_list "$local_dir"; else dual_rpc_list "$local_dir"; fi); then
      local_filtered_listing=$(dual_panel_filter_listing "$local_listing" "$local_filter") || local_filtered_listing='{"Entries":[]}'
      [[ "$local_dir" == / ]] || printf '  DIR  ..  (parent; enter L ..)\n'
      [[ -z "$local_filter" ]] || printf '  Filter: %q\n' "$local_filter"
      mapfile -t entries < <(jq -c '.Entries[]?' <<< "$local_filtered_listing")
      for i in "${!entries[@]}"; do
        entry="${entries[$i]}"
        name=$(jq -r '.Name + "\u0001"' <<< "$entry"); name="${name%$'\001'}"
        type=$(jq -r '.Type' <<< "$entry")
        case "$type" in 1) type=DIR ;; 2) type=LINK ;; *) type=FILE ;; esac
        printf '  %4d) %-4s %q\n' "$((i+1))" "$type" "$name"
      done
    else echo '  [ERROR] Left directory is unavailable.'; fi
    printf '\n%s: %q\n' "$(dual_panel_label mfs)" "$mfs_dir"
    if mfs_listing=$(dual_rpc_list "$mfs_dir"); then
      mfs_filtered_listing=$(dual_panel_filter_listing "$mfs_listing" "$mfs_filter") || mfs_filtered_listing='{"Entries":[]}'
      [[ "$mfs_dir" == / ]] || printf '  DIR  ..  (parent; enter M ..)\n'
      if (( $(jq '.Entries | length' <<< "$mfs_listing") >= 1000 )); then
        large_mfs_directory_seen=true
      fi
      [[ -z "$mfs_filter" ]] || printf '  Filter: %q\n' "$mfs_filter"
      mapfile -t entries < <(jq -c '.Entries[]?' <<< "$mfs_filtered_listing")
      for i in "${!entries[@]}"; do
        entry="${entries[$i]}"
        name=$(jq -r '.Name + "\u0001"' <<< "$entry"); name="${name%$'\001'}"
        type=$(jq -r '.Type' <<< "$entry")
        printf '  %4d) %-4s %q\n' "$((i+1))" "$([[ "$type" == 1 ]] && echo DIR || echo FILE)" "$name"
      done
    else echo '  [ERROR] MFS directory is unavailable.'; fi
    [[ -z "$message" ]] || printf '[INFO] %s\n' "$message"
    message=''
    echo 'L/M browse | F filter | C/M transfer | D delete | MK new folder | RN rename'
    echo 'W switch mode | X MFS actions | I details | P preview | Y CID | Q quit'
    read -r -p 'Panel and entry (L 1 / M .. / F L photo / C L 1 / MK M / RN L 1): ' panel choice extra || return 0
    [[ "${panel,,}" != m || -n "$extra" ]] || panel=browse_mfs
    case "${panel,,}" in
      w)
        dual_panel_switch_mode
        local_filter=''; mfs_filter=''
        continue ;;
      q|quit)
        if [[ "$large_mfs_directory_seen" == true ]]; then
          echo '[INFO] An MFS folder with 1,000+ entries was listed. Large MFS folders can take longer to load over RPC.'
          if [[ -t 0 ]]; then
            read -r -p 'Press Enter to continue...' answer || :
          fi
        fi
        return 0 ;;
      f|find)
        case "${choice,,}" in
          l|local)
            local_filter="$extra"
            if [[ -z "$local_filter" ]]; then message='Local filter cleared.'
            else
              local_filtered_listing=$(dual_panel_filter_listing "$local_listing" "$local_filter") || local_filtered_listing='{"Entries":[]}'
              filter_count=$(jq '.Entries | length' <<< "$local_filtered_listing")
              if (( filter_count == 0 )); then message='No Local entries match the filter.'
              else message="Local filter: $(printf '%q' "$local_filter") ($filter_count matches)."; fi
            fi ;;
          m|mfs)
            mfs_filter="$extra"
            if [[ -z "$mfs_filter" ]]; then message='MFS filter cleared.'
            else
              mfs_filtered_listing=$(dual_panel_filter_listing "$mfs_listing" "$mfs_filter") || mfs_filtered_listing='{"Entries":[]}'
              filter_count=$(jq '.Entries | length' <<< "$mfs_filtered_listing")
              if (( filter_count == 0 )); then message='No MFS entries match the filter.'
              else message="MFS filter: $(printf '%q' "$mfs_filter") ($filter_count matches)."; fi
            fi ;;
          *) message='Use F followed by L/M and an optional search term.' ;;
        esac
        continue ;;
      mk)
        case "${choice,,}" in
          l|local) source_backend=local; dir="$local_dir"; listing="$local_filtered_listing" ;;
          m|mfs) source_backend=mfs; dir="$mfs_dir"; listing="$mfs_filtered_listing" ;;
          *) message='Use MK followed by L or M.'; continue ;;
        esac
        if [[ -z "$listing" ]]; then
          message='The selected panel is unavailable.'
          continue
        fi
        printf -v prompt 'New folder in %s %q' "$source_backend" "$dir"
        if dual_panel_prompt_name "$prompt"; then
          dual_panel_create_folder "$(dual_panel_provider "$source_backend")" "$dir" "$NEW_ENTRY_NAME" || :
        else message='Cancelled.'; fi
        continue ;;
      d|rn|i|p|x|y)
        case "${choice,,}" in
          l|local) source_backend=local; dir="$local_dir"; listing="$local_filtered_listing" ;;
          m|mfs) source_backend=mfs; dir="$mfs_dir"; listing="$mfs_filtered_listing" ;;
          *) message='Use an action followed by L/M and an entry number.'; continue ;;
        esac
        [[ "$extra" =~ ^[0-9]{1,6}$ && -n "$listing" ]] || {
          message='Choose a valid entry number.'
          continue
        }
        mapfile -t entries < <(jq -c '.Entries[]?' <<< "$listing")
        extra=$((10#$extra))
        (( extra >= 1 && extra <= ${#entries[@]} )) || {
          message='That entry number is outside the current listing.'
          continue
        }
        entry="${entries[$((extra-1))]}"
        name=$(jq -r '.Name + "\u0001"' <<< "$entry"); name="${name%$'\001'}"
        type=$(jq -r '.Type' <<< "$entry")
        case "${panel,,}" in
          i|p|x|y)
            if [[ "$type" != 0 && "$type" != 1 ]]; then
              message='Select a file or folder first.'
              continue
            fi
            local detail_path cid_details
            dual_panel_child_path detail_path "$dir" "$name"
            provider=$(dual_panel_provider "$source_backend")
            case "${panel,,}" in
              x)
                if [[ "$provider" == mfs ]]; then explorer_mfs_actions "$detail_path" "$type" "$source_backend" "$dir" || :
                else message='Select an MFS entry for actions.'; fi ;;
              i) "explorer_${provider}_details" "$detail_path" || message='Could not read details.' ;;
              p)
                if [[ "$type" == 0 ]]; then
                  explorer_preview "$provider" "$detail_path" || message='Could not preview the file.'
                else message='Select a regular file to preview.'; fi ;;
              y)
                if [[ "$provider" == mfs ]] && cid_details=$(dual_rpc_stat "$detail_path" "$type"); then
                  message="CID: ${cid_details%% *}"
                else message='Could not read a CID. Select an MFS entry.'; fi ;;
            esac
            continue ;;
        esac
        if [[ "${panel,,}" == rn ]]; then
          if [[ "$type" != 0 && "$type" != 1 ]]; then
            message='Select a file or folder to rename.'
            continue
          fi
          printf -v prompt 'Rename %q in %s' "$name" "$source_backend"
          if dual_panel_prompt_name "$prompt"; then
            dual_panel_rename_entry "$(dual_panel_provider "$source_backend")" "$dir" "$name" "$type" "$NEW_ENTRY_NAME" || :
          else message='Cancelled.'; fi
          continue
        fi
        if [[ "$type" != 0 && "$type" != 1 &&
              ! ( "$source_backend" == local && "$type" == 2 ) ]]; then
          message='Parent rows and unsupported entry types cannot be deleted.'
          continue
        fi
        if dual_panel_confirm_delete "$source_backend" "$name" "$type" "$local_dir" "$mfs_dir"; then
          recursive_confirmed=false
          [[ "$type" != 1 ]] || recursive_confirmed=true
          dual_panel_delete_entry "$source_backend" "$name" "$type" \
            "$local_dir" "$mfs_dir" "$recursive_confirmed" || :
          message="$DUAL_PANEL_DELETE_MESSAGE"
        else
          message='Deletion cancelled.'
        fi
        continue ;;
      c|m)
        [[ "${panel,,}" == c ]] && action=cp || action=mv
        case "${choice,,}" in
          l|local) source_backend=local; dir="$local_dir"; listing="$local_filtered_listing" ;;
          m|mfs) source_backend=mfs; dir="$mfs_dir"; listing="$mfs_filtered_listing" ;;
          *) message='Use C/M followed by L/M and an entry number.'; continue ;;
        esac
        [[ "$extra" =~ ^[0-9]{1,6}$ && -n "$listing" ]] || {
          message='Choose a valid entry number to transfer.'
          continue
        }
        mapfile -t entries < <(jq -c '.Entries[]?' <<< "$listing")
        extra=$((10#$extra))
        (( extra >= 1 && extra <= ${#entries[@]} )) || {
          message='That entry number is outside the current listing.'
          continue
        }
        entry="${entries[$((extra-1))]}"
        name=$(jq -r '.Name + "\u0001"' <<< "$entry"); name="${name%$'\001'}"
        type=$(jq -r '.Type' <<< "$entry")
        if [[ "$action" == mv ]]; then
          read -r -p "Move $(printf '%q' "$name") from $(dual_panel_label "$source_backend") to the other panel? [y/N]: " answer || answer=''
          ui_is_yes "$answer" || { message='Move cancelled.'; continue; }
        fi
        dual_panel_transfer_entry "$action" "$source_backend" "$name" "$type" \
          "$local_dir" "$mfs_dir" || :
        message="$DUAL_PANEL_TRANSFER_MESSAGE"
        continue ;;
      l|local) dir="$local_dir"; listing="$local_filtered_listing" ;;
      m|mfs|browse_mfs) dir="$mfs_dir"; listing="$mfs_filtered_listing" ;;
      *) continue ;;
    esac
    if [[ "$choice" == .. ]]; then
      dir="${dir%/*}"; dir="${dir:-/}"
    else
      [[ "$choice" =~ ^[0-9]{1,6}$ && -n "$listing" ]] || continue
      mapfile -t entries < <(jq -c '.Entries[]?' <<< "$listing")
      choice=$((10#$choice)); (( choice >= 1 && choice <= ${#entries[@]} )) || continue
      entry="${entries[$((choice-1))]}"
      [[ $(jq -r '.Type' <<< "$entry") == 1 ]] || { echo 'Read-only preview: files and links are not opened.'; continue; }
      name=$(jq -r '.Name + "\u0001"' <<< "$entry"); name="${name%$'\001'}"
      [[ "$dir" == / ]] && dir="/$name" || dir="${dir%/}/$name"
    fi
    case "${panel,,}" in l|local) local_dir="$dir" ;; m|mfs|browse_mfs) mfs_dir="$dir" ;; esac
  done
}

navegar_dos_pane() {
  local local_dir="${1:-}" mfs_dir="${2:-/}"
  if [[ -t 0 && -t 1 && -n "${TERM:-}" && "$TERM" != dumb &&
        "${MFS_BROWSER_MODE:-}" != numeric && "${MENU_MODE:-}" != numeric ]]; then
    navegar_dos_pane_terminal "$local_dir" "$mfs_dir"
  else
    dual_panel_numeric "$local_dir" "$mfs_dir"
  fi
}
