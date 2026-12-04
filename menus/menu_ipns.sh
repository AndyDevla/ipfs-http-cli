#  7. IPNS
# ══════════════════════════════════════════════
menu_ipns() {
  while true; do
    if ! ui_menu_select 'IPNS / Keys' 0 "$IPFS_API_URL" \
      1 'Publish MFS path to IPNS' 2 'Resolve IPNS name' 3 'List keys' \
      4 'Generate new key' '!5' 'Delete key' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1)
        echo "${CYAN}  Select file or directory from MFS to publish:${RESET}"
        seleccionar_mfs_origen
        [[ -n "$MFS_ORIGEN" ]] || continue
        local cid_pub
        cid_pub=$(api_json "files/stat?arg=$(urlencode "$MFS_ORIGEN")" \
          | jq -r '.Hash // empty' 2>/dev/null)
        if [ -z "$cid_pub" ]; then
          echo "${RED}❌ Could not get CID for $MFS_ORIGEN${RESET}"
          pause; continue
        fi
        local key_name
        ui_form_header 'Publish to IPNS' "MFS path: $(printf '%q' "$MFS_ORIGEN")" "CID: $cid_pub" \
          'Available keys | Enter uses self | Esc cancels'
        api_json "key/ls" | jq -r '.Keys[] | "    \(.Id)  \(.Name)"' 2>/dev/null
        ui_read_field 'Key name (Enter = self): ' key_name || continue
        key_name="${key_name:-self}"
        ui_show_result 'IPNS Publication' apij "name/publish?arg=$(urlencode "/ipfs/$cid_pub")&key=$(urlencode "$key_name")"
        ;;
      2)
        ui_read_field "IPNS name or PeerID: " name || continue
        ui_show_result 'IPNS Resolution' apij "name/resolve?arg=$(urlencode "$name")" ;;
      3)
        ui_show_result 'Keys' apij "key/ls" ;;
      4)
        ui_read_field "New key name: " name || continue
        ui_show_result 'Generate Key' apij "key/gen?arg=$(urlencode "$name")" ;;
      5)
        ui_read_field "Key name to delete: " name || continue
        [[ -n "$name" ]] || continue
        ui_confirm_inline "Delete IPNS key $(printf '%q' "$name")?" || continue
        ui_show_result 'Delete Key' apij "key/rm?arg=$(urlencode "$name")" ;;
      0) break ;;
      *) echo "${RED}Invalid option${RESET}"; sleep 1 ;;
    esac
  done
}
