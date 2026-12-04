# ══════════════════════════════════════════════
#  5. NETWORK
# ══════════════════════════════════════════════
network_provider_output() { apij "$1"; }

menu_network() {
  while true; do
    if ! ui_menu_select 'Network / Swarm' 1 "$IPFS_API_URL" \
      1 'Connected peers' 2 'Node addresses' 3 'Connect to peer' '!4' 'Disconnect peer' \
      5 'Find peer in DHT' 6 'Find CID providers' 7 'Ping peer' 8 'List bootstrap peers' \
      0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1) ui_show_result 'Connected Peers' apij "swarm/peers" ;;
      2) ui_show_result 'Node Addresses' apij "swarm/addrs/local" ;;
      3)
        ask "Peer multiaddr: " peer
        apij "swarm/connect?arg=$(urlencode "$peer")"
        pause ;;
      4)
        ask "Peer multiaddr: " peer
        apij "swarm/disconnect?arg=$(urlencode "$peer")"
        pause ;;
      5)
        ask "PeerID: " peer
        ui_show_result 'Find Peer' apij "routing/findpeer?arg=$(urlencode "$peer")" ;;
      6)
        ask "CID: " cid
        ui_show_result 'CID Providers' network_provider_output "routing/findprovs?arg=$(urlencode "$cid")" ;;
      7)
        ask "PeerID: " peer
        api_json "ping?arg=$(urlencode "$peer")&count=5" | jq .
        pause ;;
      8)
        ui_show_result 'Bootstrap Peers' apij "bootstrap/list" ;;
      0) break ;;
      *) echo "${RED}Invalid option${RESET}"; sleep 1 ;;
    esac
  done
}
