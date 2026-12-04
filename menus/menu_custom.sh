# Custom RPC command
menu_custom() {
  local cmd
  while true; do
    ui_form_header 'Custom RPC Command' \
      "${ACTIVE_PROFILE:-default} | $IPFS_API_URL" \
      'Enter the RPC endpoint and parameters.' \
      'Examples: id | files/stat?arg=/self | pin/ls?type=recursive' \
      'Enter runs the command | Esc or 0 returns'
    ui_read_field 'api/v0/ > ' cmd || return 0
    [[ "$cmd" != 0 ]] || return 0
    [[ -n "$cmd" ]] || continue
    case "${cmd%%\?*}" in
      id|version|files/stat|repo/stat|stats/bw|stats/bitswap|diag/sys|key/ls|name/resolve)
        ui_show_result 'RPC Result' api_custom_output "$cmd" || : ;;
      *)
        api_custom_output "$cmd" || :
        pause ;;
    esac
  done
}
