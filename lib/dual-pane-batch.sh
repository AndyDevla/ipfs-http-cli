#!/bin/bash

# Name-based marks, never shell expressions or positional indices. Types are
# captured when marked so a later refresh cannot silently authorize recursion.
dual_panel_mark_index() {
  local prefix="$1" wanted="$2" mark_index
  declare -p "${prefix}_marks" &>/dev/null || return 1
  local -n marked_names="${prefix}_marks"
  for mark_index in "${!marked_names[@]}"; do
    if [[ "${marked_names[$mark_index]}" == "$wanted" ]]; then
      printf '%s' "$mark_index"
      return 0
    fi
  done
  return 1
}

dual_panel_unmark() {
  local prefix="$1" wanted="$2" mark_index
  local -n marked_names="${prefix}_marks" marked_types="${prefix}_mark_types"
  local -a kept_names=() kept_types=()
  for mark_index in "${!marked_names[@]}"; do
    [[ "${marked_names[$mark_index]}" == "$wanted" ]] && continue
    kept_names+=("${marked_names[$mark_index]}")
    kept_types+=("${marked_types[$mark_index]}")
  done
  marked_names=("${kept_names[@]}")
  marked_types=("${kept_types[@]}")
}

dual_panel_mark_entry() {
  local prefix="$1" entry_name="$2" entry_type="$3" mode="${4:-toggle}"
  local -n marked_names="${prefix}_marks" marked_types="${prefix}_mark_types"
  [[ -n "$entry_name" && "$entry_name" != . && "$entry_name" != .. &&
     "$entry_name" != */* ]] || return 1
  [[ "$entry_type" == 0 || "$entry_type" == 1 ||
     "$entry_type" == 2 ]] || return 1
  if [[ "$entry_type" == 2 ]] && ! dual_panel_is_local "$prefix"; then return 1; fi
  if dual_panel_mark_index "$prefix" "$entry_name" >/dev/null; then
    [[ "$mode" != toggle ]] || dual_panel_unmark "$prefix" "$entry_name"
  else
    marked_names+=("$entry_name")
    marked_types+=("$entry_type")
  fi
}

dual_panel_mark_visible() {
  local prefix="$1" mode="$2" entry_index entry_name entry_type
  local -n visible_names="${prefix}_names" visible_types="${prefix}_types"
  local -n marked_names="${prefix}_marks" marked_types="${prefix}_mark_types"
  local -A existing=() removed=()
  local -a additions=() addition_types=() kept=() kept_types=()
  for entry_name in "${marked_names[@]}"; do existing["$entry_name"]=1; done
  for entry_index in "${!visible_names[@]}"; do
    entry_name="${visible_names[$entry_index]}"; entry_type="${visible_types[$entry_index]}"
    [[ -n "$entry_name" && "$entry_name" != . && "$entry_name" != .. &&
       "$entry_name" != */* ]] || continue
    [[ "$entry_type" == 0 || "$entry_type" == 1 ||
       "$entry_type" == 2 ]] || continue
    if [[ "$entry_type" == 2 ]] && ! dual_panel_is_local "$prefix"; then continue; fi
    if [[ "${existing["$entry_name"]:-}" == 1 ]]; then
      [[ "$mode" != toggle ]] || removed["$entry_name"]=1
    else
      additions+=("$entry_name"); addition_types+=("$entry_type")
    fi
  done
  for entry_index in "${!marked_names[@]}"; do
    entry_name="${marked_names[$entry_index]}"
    [[ "${removed["$entry_name"]:-}" != 1 ]] || continue
    kept+=("$entry_name"); kept_types+=("${marked_types[$entry_index]}")
  done
  marked_names=("${kept[@]}" "${additions[@]}")
  marked_types=("${kept_types[@]}" "${addition_types[@]}")
}

dual_panel_prune_marks() {
  local prefix="$1" entry_name entry_index
  local -n marked_names="${prefix}_marks" marked_types="${prefix}_mark_types"
  local -n full_names="${prefix}_all_names"
  local -A present=()
  local -a kept=() kept_types=()
  for entry_name in "${full_names[@]}"; do present["$entry_name"]=1; done
  for entry_index in "${!marked_names[@]}"; do
    entry_name="${marked_names[$entry_index]}"
    [[ "${present["$entry_name"]:-}" == 1 ]] || continue
    kept+=("$entry_name"); kept_types+=("${marked_types[$entry_index]}")
  done
  marked_names=("${kept[@]}"); marked_types=("${kept_types[@]}")
}

dual_panel_mark_counts() {
  local prefix="$1" entry_name hidden=0
  declare -p "${prefix}_marks" &>/dev/null || return 0
  local -n marked_names="${prefix}_marks"
  (( ${#marked_names[@]} > 0 )) || return 0
  local -n visible_names="${prefix}_names"
  local -A visible=()
  for entry_name in "${visible_names[@]}"; do visible["$entry_name"]=1; done
  for entry_name in "${marked_names[@]}"; do
    [[ "${visible["$entry_name"]:-}" == 1 ]] || hidden=$((hidden+1))
  done
  printf '%s marked (%s hidden)' "${#marked_names[@]}" "$hidden"
}

dual_panel_batch_ask() {
  local prompt="$1"
  if [[ -n "${terminal_state:-}" ]]; then stty "$terminal_state" 2>/dev/null || :; fi
  if [[ "${terminal_started:-false}" == true ]]; then
    printf '\033[2J\033[H\033[?25h'
  fi
  printf '%s\n' "$prompt"
  IFS= read -r DUAL_PANEL_BATCH_ANSWER || DUAL_PANEL_BATCH_ANSWER=''
  if [[ "${terminal_started:-false}" == true ]]; then
    [[ -z "${terminal_state:-}" ]] || stty -echo -icanon 2>/dev/null || :
    printf '\033[?25l'
    UI_SCREEN_GEOMETRY=''
  fi
}

dual_panel_batch_view() {
  UI_RESULT_NESTED=1 ui_show_result "$1" printf '%s\n' "$2" || :
  [[ "${terminal_started:-false}" != true ]] || printf '\033[?25l'
  UI_SCREEN_GEOMETRY=''
}

# Destination checks never authorize replacement. The existing transfer helper
# independently rechecks before copying, protecting destinations appearing later.
dual_panel_batch_destination() {
  local backend="$1" entry_name="$2" listing destination
  if [[ "$backend" == local ]]; then
    listing=$(dual_rpc_list "$mfs_dir") || return 2
  elif [[ "${DUAL_PANEL_MODE:-local}" == mfs ]]; then
    listing=$(dual_rpc_list "$local_dir") || return 2
  else
    dual_panel_child_path destination "$local_dir" "$entry_name"
    [[ ! -e "$destination" && ! -L "$destination" ]]
    return $?
  fi
  if jq -e --arg name "$entry_name" 'any(.Entries[]?; .Name == $name)' <<< "$listing" >/dev/null; then
    return 1
  fi
}

dual_panel_run_batch() {
  local batch_action="$1" batch_backend="$2" batch_index entry_name entry_type
  local source_listing source_dir review='' result='' warning='' hidden=0 directories=0 links=0
  local answer destination_status entry_status completed=0 failed=0 skipped=0 processed=0
  local skip_conflicts=false exclude_links=false entry_result summary total
  local DUAL_PANEL_BATCH_ACTIVE=true DUAL_PANEL_BATCH_CANCEL_REQUESTED=false
  local DUAL_PANEL_BATCH_PROGRESS=''
  local DUAL_PANEL_BATCH_ANSWER=''
  local -n batch_marks="${batch_backend}_marks" batch_types="${batch_backend}_mark_types"
  local -a batch_names=("${batch_marks[@]}") batch_entry_types=("${batch_types[@]}")
  total=${#batch_names[@]}
  (( total > 0 )) || return 1
  [[ "$batch_action" == cp || "$batch_action" == mv || "$batch_action" == rm ]] || return 1
  [[ "$batch_backend" == local ]] && source_dir="$local_dir" || source_dir="$mfs_dir"
  for batch_index in "${!batch_names[@]}"; do
    entry_name="${batch_names[$batch_index]}"; entry_type="${batch_entry_types[$batch_index]}"
    dual_panel_index_of "$batch_backend" "$entry_name" >/dev/null || hidden=$((hidden+1))
    [[ "$entry_type" != 1 ]] || directories=$((directories+1))
    [[ "$entry_type" != 2 ]] || links=$((links+1))
    case "$entry_type" in 0) answer=FILE ;; 1) answer=DIR ;; 2) answer=LINK ;; *) answer=UNKNOWN ;; esac
    printf -v entry_result '%s %q' "$answer" "$entry_name"
    review+="$entry_result"$'\n'
  done
  warning="Batch ${batch_action^^}: $total marked entries ($hidden hidden; $directories folders; $links links)."
  if [[ "$batch_action" == rm ]]; then
    warning+=" Delete from $(dual_panel_label "$batch_backend")."
    (( directories == 0 )) || warning+=$'\n''Delete folders RECURSIVELY, including their contents.'
    (( links == 0 )) || warning+=$'\n''Local links: remove links only, not their targets.'
    if ! dual_panel_is_local "$batch_backend"; then
      warning+=$'\n''MFS references only; no immediate space release or GC.'
    else
      warning+=$'\n''Permanent Local deletion; no trash.'
    fi
  else
    warning+=$'\n'"Destination: $(printf '%q' "$([[ "$batch_backend" == local ]] && printf '%s' "$mfs_dir" || printf '%s' "$local_dir")")."
  fi
  # Copy starts directly. Move/delete retain one brief safety confirmation;
  # the full name review is optional rather than an obligatory extra screen.
  if [[ "$batch_action" != cp ]]; then
    while true; do
      dual_panel_batch_ask "$warning"$'\n''Y: confirm batch | V: review names | Enter/N: cancel'
      answer="${DUAL_PANEL_BATCH_ANSWER,,}"
      case "$answer" in
        v) dual_panel_batch_view 'Batch Review' "$warning"$'\n'"$review" ;;
        y) break ;;
        *) message='Batch cancelled; marks kept.'; return 0 ;;
      esac
    done
  fi
  if [[ "$batch_action" != rm && $links -gt 0 ]]; then
    dual_panel_batch_ask 'Links cannot be copied/moved. E: exclude links and continue | Enter: cancel batch'
    if [[ "${DUAL_PANEL_BATCH_ANSWER,,}" != e ]]; then
      message='Batch cancelled; marks kept.'; return 0
    fi
    exclude_links=true
  fi
  # Validate names and original types against a fresh source listing.
  if dual_panel_is_local "$batch_backend"; then
    source_listing=$(dual_local_list "$source_dir") || source_listing=''
  else
    source_listing=$(dual_rpc_list "$source_dir") || source_listing=''
  fi
  if [[ -z "$source_listing" ]]; then
    message='Could not verify the batch source; nothing was changed. Marks kept.'
    return 0
  fi
  # Do not replay keys queued before a batch confirmation into later operations.
  pending_keys=(); pending_key_index=0
  for batch_index in "${!batch_names[@]}"; do
    if [[ "${terminal_started:-false}" == true ]] && dual_panel_read_key 0.01; then
      case "$MFS_KEY" in q|escape) DUAL_PANEL_BATCH_CANCEL_REQUESTED=true ;; esac
    fi
    [[ "$DUAL_PANEL_BATCH_CANCEL_REQUESTED" != true ]] || break
    entry_name="${batch_names[$batch_index]}"; entry_type="${batch_entry_types[$batch_index]}"
    printf -v entry_result '%q' "$entry_name"
    if [[ "$exclude_links" == true && "$entry_type" == 2 ]]; then
      result+="SKIPPED link: $entry_result"$'\n'
      skipped=$((skipped+1)); processed=$((processed+1)); continue
    fi
    if ! jq -e --arg name "$entry_name" --argjson type "$entry_type" \
        'any(.Entries[]?; .Name == $name and .Type == $type)' \
        <<< "$source_listing" >/dev/null; then
      result+="FAILED missing or changed type: $entry_result"$'\n'
      failed=$((failed+1)); processed=$((processed+1)); continue
    fi
    if [[ "$batch_action" != rm ]]; then
      if dual_panel_batch_destination "$batch_backend" "$entry_name"; then
        destination_status=0
      else destination_status=$?; fi
      if (( destination_status == 2 )); then
        result+="FAILED destination check: $entry_result"$'\n'
        failed=$((failed+1)); processed=$((processed+1)); continue
      elif (( destination_status == 1 )); then
        if [[ "$skip_conflicts" != true ]]; then
          dual_panel_batch_ask "Destination exists: $entry_result"$'\n''S: skip | A: skip all remaining conflicts | C/Enter: cancel remainder'
          case "${DUAL_PANEL_BATCH_ANSWER,,}" in
            s) : ;;
            a) skip_conflicts=true ;;
            *) DUAL_PANEL_BATCH_CANCEL_REQUESTED=true; break ;;
          esac
        fi
        result+="SKIPPED existing destination: $entry_result"$'\n'
        skipped=$((skipped+1)); processed=$((processed+1)); continue
      fi
    fi
    message="Batch $((batch_index+1))/$total: $entry_result | Q/Esc stops after current entry"
    DUAL_PANEL_BATCH_PROGRESS="Batch $((batch_index+1))/$total | Q/Esc stops after current entry"
    if [[ "${terminal_started:-false}" == true ]]; then
      if dual_panel_run_transfer "$batch_action" "$batch_backend" "$entry_name" "$entry_type" \
          "$local_dir" "$mfs_dir" "$active"; then entry_status=0
      else entry_status=$?; fi
      entry_result+=": $DUAL_PANEL_TRANSFER_MESSAGE"
    elif [[ "$batch_action" == rm ]]; then
      if dual_panel_delete_entry "$batch_backend" "$entry_name" "$entry_type" \
          "$local_dir" "$mfs_dir" true; then entry_status=0
      else entry_status=$?; fi
      entry_result+=": $DUAL_PANEL_DELETE_MESSAGE"
    else
      if dual_panel_transfer_entry "$batch_action" "$batch_backend" "$entry_name" "$entry_type" \
          "$local_dir" "$mfs_dir"; then entry_status=0
      else entry_status=$?; fi
      entry_result+=": $DUAL_PANEL_TRANSFER_MESSAGE"
    fi
    if (( entry_status == 0 )); then
      completed=$((completed+1))
      dual_panel_unmark "$batch_backend" "$entry_name"
      result+="OK $entry_result"$'\n'
    else
      failed=$((failed+1))
      result+="FAILED $entry_result"$'\n'
    fi
    processed=$((processed+1))
  done
  # Include unprocessed names, not only a count, when stopped midway.
  for ((batch_index=processed; batch_index<total; batch_index++)); do
    printf -v entry_result '%q' "${batch_names[$batch_index]}"
    result+="NOT PROCESSED: $entry_result"$'\n'
  done
  summary="Batch: $completed completed; $failed failed; $skipped skipped; $((total-processed)) not processed."
  message="$summary"
  if (( failed > 0 || skipped > 0 || processed < total )); then
    dual_panel_batch_view 'Batch Results' "$summary"$'\n'"$result"
  else
    DUAL_PANEL_BATCH_SUMMARY="$summary"
  fi
  local_refresh=true; mfs_refresh=true
  DUAL_PANEL_TRANSFER_STATUS=''
}
