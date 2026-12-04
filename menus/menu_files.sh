# ══════════════════════════════════════════════
#  2. FILES
# ══════════════════════════════════════════════
menu_files() {
  while true; do
    if ! ui_menu_select 'Files' 0 "$IPFS_API_URL" \
      1 'Upload file to IPFS only' 2 'Upload directory to IPFS only' \
      6 'Download content by CID' \
      7 'View content by CID (cat)' 8 'List CID links (ls)' 9 'DAG stats' \
      10 'Export CAR' 11 'Import CAR' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1)
        local _last_dir="/home"
        ask "  wrap-with-directory? (y/n) [y]: " wrap_ans
        [[ -z "$wrap_ans" || "$wrap_ans" =~ ^[Yy]$ ]] && wrap="true" || wrap="false"
        ask "  only-hash (dry run, no upload)? (y/n) [n]: " hash_ans
        [[ "$hash_ans" =~ ^[Yy]$ ]] && ohash="true" || ohash="false"
        while true; do
          seleccionar_ruta "file" "$_last_dir"
          [ -z "$RUTA_SELECCIONADA" ] && break
          _last_dir=$(dirname "$RUTA_SELECCIONADA")
          local file_name
          file_name=$(basename "$RUTA_SELECCIONADA")
          echo "${GREEN}Uploading: $RUTA_SELECCIONADA${RESET}"
          local cid
          cid=$(rpc_add_path "$RUTA_SELECCIONADA" 0 "$ADD_DEFAULTS&wrap-with-directory=$wrap&only-hash=$ohash") || cid=''
          if [ -z "$cid" ]; then
            echo "${RED}❌ Upload failed:${RESET}"
          else
            echo "${GREEN}✅ CID: $cid${RESET}"
          fi
          echo
          ask "Continue uploading files? (y/n): " _again
          [[ "$_again" =~ ^[Yy]$ ]] || break
        done
        pause ;;

      2)
        local _last_dir="/home"
        ask "  only-hash (dry run, no upload)? (y/n) [n]: " hash_ans
        [[ "$hash_ans" =~ ^[Yy]$ ]] && ohash="&only-hash=true" || ohash=""
        while true; do
          seleccionar_ruta "directory" "$_last_dir"
          [ -z "$RUTA_SELECCIONADA" ] && break
          _last_dir=$(dirname "$RUTA_SELECCIONADA")
          echo "${GREEN}Uploading directory: $RUTA_SELECCIONADA${RESET}"
          echo "${YELLOW}(may take several minutes for large directories)${RESET}"
          local cid
          cid=$(rpc_add_path "$RUTA_SELECCIONADA" 1 "$ADD_DEFAULTS$ohash") || cid=''
          if [ -z "$cid" ]; then
            echo "${RED}❌ Upload failed:${RESET}"
          else
            echo "${GREEN}✅ CID: $cid${RESET}"
          fi
          echo
          ask "Continue uploading directories? (y/n): " _again
          [[ "$_again" =~ ^[Yy]$ ]] || break
        done
        pause ;;

      6)
        ask "CID to download: " cid
        seleccionar_ruta "directory"
        [ -z "$RUTA_SELECCIONADA" ] && pause && continue
        rpc_download_to "$cid" '' '' auto 0 "$RUTA_SELECCIONADA"
        pause ;;

      7)
        ask "CID or path: " cid
        api "cat?arg=$(urlencode "$cid")"
        echo; pause ;;

      8)
        ask "CID or path: " cid
        ui_show_result 'CID Links' apij "ls?arg=$(urlencode "$cid")" ;;

      9)
        ask "CID: " cid
        ui_show_result 'DAG Statistics' apij "dag/stat?arg=$(urlencode "$cid")" ;;

      10)
        ask "Root CID: " cid
        ask "Output file (.car): " out
        rpc_export_car "$cid" "$out"
        pause ;;

      11)
        ask ".car file path: " car_file
        rpc_import_car "$car_file"
        pause ;;

      0) break ;;
      *) echo "${RED}Invalid option${RESET}"; sleep 1 ;;
    esac
  done
}
