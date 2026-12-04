#!/bin/bash

explorer_action_menu() {
  if [[ "${terminal_started:-false}" == true ]]; then
    UI_MENU_NESTED=1 ui_menu_select "$@"
  else
    MENU_MODE=numeric ui_menu_select "$@"
  fi
}

explorer_action_view() {
  if [[ "${terminal_started:-false}" == true ]]; then
    dual_panel_batch_view "$1" "$2"
  else
    printf '\n%s\n%s\n' "$1" "$2"
  fi
}

explorer_action_ask() {
  dual_panel_batch_ask "$1"
  [[ -n "$DUAL_PANEL_BATCH_ANSWER" ]]
}

# Sets ACTION_KEY_ID. Numbered choices preserve key names with spaces.
explorer_pick_key() {
  local reply key label index
  local -a key_ids=() options=()
  ACTION_KEY_ID=''
  reply=$(api_json 'key/ls?ipns-base=base36' 2>&1) || {
    explorer_action_view 'Keys unavailable' "$reply"
    return 1
  }
  while IFS= read -r -d '' key && IFS= read -r -d '' label; do
    key_ids+=("$key")
    printf -v label '%q · %s' "$label" "$key"
    options+=("${#key_ids[@]}" "$label")
  done < <(jq -rj '.Keys[]? | select((.Id | strings | test("^[A-Za-z0-9]+$")) and
      (.Name | strings | length > 0)) | .Id, "\u0000", .Name, "\u0000"' <<< "$reply")
  if [[ "${1:-existing}" == create ]]; then options+=(n 'Create a new key'); fi
  explorer_action_menu 'Choose an IPNS key' 0 "Profile: ${ACTIVE_PROFILE:-default}" \
    "${options[@]}" 0 'Cancel' || return 1
  case "$MENU_SELECTED" in
    0) return 1 ;;
    n) return 0 ;;
  esac
  index=$((MENU_SELECTED-1))
  ACTION_KEY_ID="${key_ids[$index]}"
}

# Returns 2 for an explicit missing record and 1 for an uncertain result.
explorer_ipns_resolve() {
  local name="$1" recursive="$2" response path rpc_deadline=9
  if ! response=$(api_json "name/resolve?arg=/ipns/$name&recursive=$recursive&nocache=true&dht-timeout=5s" 2>&1); then
    case "$response" in
      *'routing: not found'*|*'IPNS record not found'*) return 2 ;;
      *) return 1 ;;
    esac
  fi
  path=$(jq -ers 'select(length == 1) | .[0].Path | strings |
    select(test("^/(ipfs|ipns)/[^[:cntrl:]]+$"))' <<< "$response") || return 1
  printf '%s\n' "$path"
}

explorer_cid_base32() {
  local response
  response=$(api_json "cid/base32?arg=$1" 2>/dev/null) || return 1
  jq -er '.Formatted | strings | select(test("^b[a-z2-7]+$"))' <<< "$response"
}

explorer_link_targets_cid() {
  local path="$1" cid="$2" target converted
  [[ "$path" == "/ipfs/$cid" ]] && return 0
  target="${path#/ipfs/}"
  [[ "$path" == /ipfs/* && "$target" =~ ^[A-Za-z0-9]+$ ]] || return 1
  target=$(explorer_cid_base32 "$target") || return 1
  converted=$(explorer_cid_base32 "$cid") || return 1
  [[ "$target" == "$converted" ]]
}

explorer_show_link() {
  local namespace="$1" id="$2" native url note
  [[ "$namespace" == ipfs || "$namespace" == ipns ]] || return 1
  [[ "$id" =~ ^[A-Za-z0-9]+$ ]] || return 1
  native="$namespace://$id"
  url="$native"
  if [[ -n "${IPFS_GATEWAY_URL:-}" ]]; then
    explorer_action_menu 'Link format' 1 "Profile: ${ACTIVE_PROFILE:-default}" \
      1 'HTTPS gateway' 2 'Native IPFS link' 0 'Back' || return 0
    case "$MENU_SELECTED" in
      1) url="${IPFS_GATEWAY_URL%/}/$namespace/$id" ;;
      2) ;;
      *) return 0 ;;
    esac
  fi
  if explorer_clipboard "$url"; then note='Copied to clipboard.'
  else note='Copy the link manually.'; fi
  explorer_action_view 'Share link' "$url"$'\n\n'"$note Retrieval was not checked."
}

explorer_share() {
  local cid="$1" resolved
  explorer_action_menu 'Share an MFS entry' 1 "CID: $cid" \
    1 'Fixed link (CID)' 2 'Updatable link (existing IPNS key)' 0 'Back' || return 0
  case "$MENU_SELECTED" in
    1) explorer_show_link ipfs "$cid" ;;
    2)
      explorer_pick_key || return 0
      if ! resolved=$(explorer_ipns_resolve "$ACTION_KEY_ID" true) ||
         ! explorer_link_targets_cid "$resolved" "$cid"; then
        explorer_action_view 'IPNS link unavailable' 'The selected key could not be verified as pointing to this content.'
        return 1
      fi
      explorer_show_link ipns "$ACTION_KEY_ID" ;;
  esac
}

explorer_publish() {
  local path="$1" kind="$2" cid="$3" previous='' previous_status=0 response
  local key new_key='' verified='' verify_status=0 id result summary
  explorer_pick_key create || return 0
  key="$ACTION_KEY_ID"
  if [[ -z "$key" ]]; then
    if ! explorer_action_ask 'New key name (letters, digits, _ or -; Enter cancels):'; then return 0; fi
    new_key="$DUAL_PANEL_BATCH_ANSWER"
    if [[ ! "$new_key" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$ || "$new_key" == self ]]; then
      explorer_action_view 'Invalid key name' 'Choose a new name other than self.'
      return 1
    fi
    printf -v summary 'Create IPNS key %q on profile %s?' "$new_key" "${ACTIVE_PROFILE:-default}"
  else
    previous=$(explorer_ipns_resolve "$key" false) || previous_status=$?
    if (( previous_status == 1 )); then
      explorer_action_view 'IPNS publication stopped' 'Could not verify the current target of this key.'
      return 1
    fi
    printf -v summary 'IPNS name: %s\nCurrent target: %q' "$key" "${previous:-No record found}"
  fi
  printf -v summary '%s\nMFS entry: %q\nNew target: /ipfs/%s\nPublish? [y/N]' "$summary" "$path" "$cid"
  explorer_action_ask "$summary" && ui_is_yes "$DUAL_PANEL_BATCH_ANSWER" || return 0

  verified=$(dual_rpc_stat "$path" "$kind" 2>/dev/null) || verified=''
  if [[ "${verified%% *}" != "$cid" ]]; then
    explorer_action_view 'IPNS publication stopped' 'The selected MFS entry changed or could not be verified.'
    return 1
  fi
  if [[ -n "$new_key" ]]; then
    if ! response=$(api_json "key/gen?arg=$(urlencode "$new_key")&ipns-base=base36" 2>&1) ||
       ! key=$(jq -er '.Id | strings | select(test("^[A-Za-z0-9]+$"))' <<< "$response"); then
      explorer_action_view 'Could not create the IPNS key' 'Check the keys on this node before retrying.'
      return 1
    fi
  else
    verified=$(explorer_ipns_resolve "$key" false) || verify_status=$?
    if [[ "$verify_status" != "$previous_status" || "$verified" != "$previous" ]]; then
      explorer_action_view 'IPNS publication stopped' 'The previous target changed or could not be rechecked. Review it again.'
      return 1
    fi
  fi
  local rpc_deadline=90
  if ! response=$(api_json "name/publish?arg=/ipfs/$cid&key=$key&ipns-base=base36" 2>&1) ||
     ! id=$(jq -er --arg expected "/ipfs/$cid" 'select(.Value == $expected) |
          .Name | strings | select(test("^[A-Za-z0-9]+$"))' <<< "$response" 2>/dev/null) ||
     [[ "$id" != "$key" ]]; then
    result='Kubo did not confirm publication. Check the IPNS name before retrying.'
    [[ -z "$new_key" ]] || result+=" The new key was created: $new_key."
    explorer_action_view 'IPNS publication unconfirmed' "$result"
    return 1
  fi
  explorer_action_view 'Published to IPNS' "ipns://$id"$'\n'"/ipfs/$cid"
}

explorer_mfs_actions() {
  local path="$1" kind="$2" slot="$3" parent="$4" choice stat cid size response destination name
  local DUAL_PANEL_BATCH_ANSWER=''
  name="${path##*/}"
  printf -v response '%q · profile %s' "$path" "${ACTIVE_PROFILE:-default}"
  explorer_action_menu 'MFS entry actions' 1 "$response" \
    1 'Share link' 2 'Publish to IPNS' 3 'Copy CID' 4 'Inspect' \
    5 'Add pin' '!6' 'Remove pin' 7 'Download' 8 'Export CAR' \
    9 'Rename' '!d' 'Delete' 0 'Back' || return 0
  choice="$MENU_SELECTED"
  case "$choice" in
    0) return 0 ;;
    4)
      response=$(explorer_mfs_details "$path" 2>&1) || :
      explorer_action_view 'MFS entry details' "$response"; return ;;
    9)
      if explorer_action_ask "New name for $(printf '%q' "$name") (Enter cancels):"; then
        dual_panel_rename_entry mfs "$parent" "$name" "$kind" "$DUAL_PANEL_BATCH_ANSWER"
      fi
      return ;;
    d)
      if dual_panel_confirm_delete "$slot" "$name" "$kind" "$local_dir" "$mfs_dir"; then
        dual_panel_delete_entry "$slot" "$name" "$kind" "$local_dir" "$mfs_dir" true || :
        message="$DUAL_PANEL_DELETE_MESSAGE"
      fi
      return ;;
  esac

  if ! stat=$(dual_rpc_stat "$path" "$kind" 2>&1); then
    explorer_action_view 'MFS entry unavailable' "$stat"
    return 1
  fi
  read -r cid size <<< "$stat"
  case "$choice" in
    1) explorer_share "$cid" ;;
    2) explorer_publish "$path" "$kind" "$cid" ;;
    3)
      if explorer_clipboard "$cid"; then message='CID copied to the clipboard.'
      else explorer_action_view 'CID (copy manually)' "$cid"; fi ;;
    5|6)
      if [[ "$choice" == 6 ]]; then
        explorer_action_ask "Remove the pin for $cid? [y/N]" && ui_is_yes "$DUAL_PANEL_BATCH_ANSWER" || return 0
        choice='pin/rm'
      else choice='pin/add'; fi
      if response=$(api_json "$choice?arg=$cid" 2>&1); then
        explorer_action_view 'Pin operation completed' "$response"
      else explorer_action_view 'Pin operation failed' "$response"; fi ;;
    7|8)
      explorer_action_ask 'Local output path (Enter cancels):' || return 0
      destination="$DUAL_PANEL_BATCH_ANSWER"
      [[ "$destination" == /* ]] || destination="$PWD/$destination"
      if [[ "$choice" == 7 ]]; then
        response=$(rpc_download_to "/ipfs/$cid" "$destination" "$cid" "$kind" "$size" 2>&1)
      else
        response=$(rpc_export_car "$cid" "$destination" 2>&1)
      fi
      explorer_action_view 'Transfer result' "${response:-The transfer did not return a result.}" ;;
  esac
}
