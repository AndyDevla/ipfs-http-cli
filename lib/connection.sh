#!/bin/bash

check_connection() {
  local rpc_deadline=5 identity version reply
  CONNECTION_STATUS='Unverified'
  if ! reply=$(api_json id) ||
     ! identity=$(jq -er '.ID | strings | select(test("^[a-zA-Z0-9]+$"))' <<< "$reply"); then
    printf '[ERROR] Could not verify the node identity.\n' >&2
    return 1
  fi
  if ! reply=$(api_json version) ||
     ! version=$(jq -er '.Version | strings | select(test("^[a-zA-Z0-9.+_-]+$"))' <<< "$reply"); then
    printf '[ERROR] Could not verify the Kubo version.\n' >&2
    return 1
  fi
  CONNECTION_STATUS="Kubo $version"
  printf '[OK] %s · %s\n' "$CONNECTION_STATUS" "$identity"
}

menu_connections() {
  local profile path choice gateway
  while ui_menu_select 'Connection profiles' 1 "$ACTIVE_PROFILE | $CONNECTION_STATUS" \
      1 'Switch profile' 2 'Add profile' 3 'Check current connection' 4 'Set sharing gateway' 0 'Back'; do
    choice="$MENU_SELECTED"
    case "$choice" in
      1)
        ui_form_header 'Switch Profile' 'Enter selects the profile | Esc cancels'
        printf '  default\n'
        for path in "$PROFILE_DIR"/*.conf; do
          [[ -f "$path" && ! -L "$path" ]] || continue
          profile="${path##*/}"
          profile="${profile%.conf}"
          [[ "$profile" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$ && "$profile" != default ]] &&
            printf '  %s\n' "$profile"
        done
        ui_read_field 'Profile name (blank to cancel): ' profile || continue
        [[ -n "$profile" ]] || continue
        if load_config "$profile"; then check_connection || :; fi
        pause ;;
      2)
        ui_form_header 'Add Profile' 'Enter saves the field | Esc cancels'
        ui_read_field 'New profile name (letters, digits, _ or -): ' profile || continue
        if [[ "$profile" == default ]] || ! path=$(profile_file "$profile"); then
          printf '[ERROR] Invalid or reserved profile name.\n' >&2
        elif [[ -e "$path" || -L "$path" ]]; then
          printf '[ERROR] That profile already exists.\n' >&2
        elif prompt_for_credentials; then
          if (umask 077; mkdir -p -- "$PROFILE_DIR" &&
              [[ -O "$PROFILE_DIR" && ! -L "$PROFILE_DIR" ]] && chmod 700 -- "$PROFILE_DIR" &&
              { IPFS_API_URL="$CONFIG_URL" IPFS_USER="$CONFIG_USER" IPFS_PASS="$CONFIG_PASS"; } &&
              config_save "$path" create); then
            if load_config "$profile"; then check_connection || :; fi
          else
            printf '[ERROR] Could not save the new profile.\n' >&2
          fi
          unset CONFIG_URL CONFIG_USER CONFIG_PASS
        fi
        pause ;;
      3) check_connection || :; pause ;;
      4)
        ui_form_header 'Sharing Gateway' "$ACTIVE_PROFILE | ${IPFS_GATEWAY_URL:-not set}"
        ui_read_field 'HTTPS gateway URL ( - clears, Enter cancels): ' gateway || continue
        [[ -n "$gateway" ]] || continue
        [[ "$gateway" != - ]] || gateway=''
        if profile_save_gateway "$ACTIVE_PROFILE" "$gateway"; then
          profile_load_gateway "$ACTIVE_PROFILE"
          printf '[OK] Sharing gateway: %s\n' "${IPFS_GATEWAY_URL:-not set}"
        else
          printf '[ERROR] Could not save the gateway. Enter an HTTPS URL without credentials, query, or fragment.\n' >&2
        fi
        pause ;;
      0) return 0 ;;
    esac
  done
}
