# ══════════════════════════════════════════════
#  1. NODE INFO
# ══════════════════════════════════════════════
menu_node() {
  while true; do
    if ! ui_menu_select 'Node Information' 1 "$IPFS_API_URL" \
      1 'Node identity (id)' 2 'IPFS version' 3 'Repository stats' \
      4 'Bandwidth live (1s)' 5 'Bitswap stats' 6 'System information' \
      7 'Active commands' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1) ui_show_result 'Node Identity' apij "id" ;;
      2) ui_show_result 'IPFS Version' apij "version" ;;
      3) ui_show_result 'Repository Statistics' apij "repo/stat?human=true" ;;
      4) (
        ui_form_header 'Bandwidth Monitor' 'Connected node | Ctrl+C stops polling'
        local _running=1
        trap '_running=0' INT
        while [ "$_running" -eq 1 ]; do
          api_json "stats/bw" | jq '{
            "Total In  (bytes)": .TotalIn,
            "Total Out (bytes)": .TotalOut,
            "Rate In   (b/s)":   .RateIn,
            "Rate Out  (b/s)":   .RateOut
          }' 2>/dev/null
          sleep 1
        done
        trap - INT
        echo "${YELLOW}Stopped.${RESET}"
        pause
      ) ;;
      5) ui_show_result 'Bitswap Statistics' apij "stats/bitswap?verbose=true&human=true" ;;
      6) ui_show_result 'System Information' apij "diag/sys" ;;
      7) ui_show_result 'Active Commands' apij "diag/cmds" ;;
      0) break ;;
      *) echo "${RED}Invalid option${RESET}"; sleep 1 ;;
    esac
  done
}
