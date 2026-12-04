# ══════════════════════════════════════════════
#  4. PINS
# ══════════════════════════════════════════════
menu_pins() {
  while true; do
    if ! ui_menu_select 'Pins' 1 "$IPFS_API_URL" \
      1 'List pins' 2 'Add pin' '!3' 'Remove pin' 4 'Verify pins' 5 'Find pins by name' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1)
        if ! ui_menu_select 'Pin Type' a '' a 'All' b 'Recursive' c 'Direct' d 'Indirect' 0 'Cancel'; then continue; fi
        tipo="$MENU_SELECTED"
        [[ "$tipo" != 0 ]] || continue
        case $tipo in
          b) ui_show_result 'Recursive Pins' apij "pin/ls?type=recursive" ;;
          c) ui_show_result 'Direct Pins' apij "pin/ls?type=direct" ;;
          d) ui_show_result 'Indirect Pins' apij "pin/ls?type=indirect" ;;
          *) ui_show_result 'All Pins' apij "pin/ls" ;;
        esac
        ;;
      2)
        ui_form_header 'Add Pin' 'Enter saves the field | Esc cancels'
        ui_read_field "CID to pin: " cid || continue
        [[ -n "$cid" ]] || continue
        local pin_name endpoint
        ui_read_field "Pin name (optional): " pin_name || continue
        endpoint="pin/add?arg=$(urlencode "$cid")"
        [[ -z "$pin_name" ]] || endpoint+="&name=$(urlencode "$pin_name")"
        ui_show_result 'Add Pin' apij "$endpoint" ;;
      3)
        ui_form_header 'Remove Pin' 'Enter saves the field | Esc cancels'
        ui_read_field "CID to unpin: " cid || continue
        [[ -n "$cid" ]] || continue
        ui_confirm_inline "Remove pin $(printf '%q' "$cid")?" || continue
        ui_show_result 'Remove Pin' apij "pin/rm?arg=$(urlencode "$cid")" ;;
      4)
        ui_show_result 'Pin Verification' apij "pin/verify" ;;
      5)
        local search endpoint
        ask "Name contains (blank lists named and unnamed pins): " search
        endpoint='pin/ls?names=true'
        [[ -z "$search" ]] || endpoint+="&name=$(urlencode "$search")"
        ui_show_result 'Pin Names' apij "$endpoint" ;;
      0) break ;;
      *) echo "${RED}Invalid option${RESET}"; sleep 1 ;;
    esac
  done
}
