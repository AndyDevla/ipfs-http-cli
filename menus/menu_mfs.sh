# ══════════════════════════════════════════════
#  3. MFS
# ══════════════════════════════════════════════
menu_mfs() {
  while true; do
    if ! ui_menu_select 'MFS - Mutable File System' 1 "$IPFS_API_URL" \
      1 'Open Local / MFS Explorer' 2 'Create directory' 3 'Copy CID to MFS' \
      4 'Move file/directory' '!5' 'Delete file/directory' \
      6 'File/directory information' 7 'Read file content' 8 'Flush MFS' \
      0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1)
        navegar_dos_pane ;;

      2)
        ask "Path to create: " path
        rpc_mutate "files/mkdir?arg=$(urlencode "$path")&parents=true" && echo "${GREEN}✅ Directory created: $path${RESET}"
        pause ;;

      3)
        # Prefix selection
        echo
        if ! ui_menu_select 'CID Prefix' 0 '' 1 '/ipfs/' 2 '/ipns/' \
          3 'Enter full path manually' 0 'Cancel'; then continue; fi
        prefix_opt="$MENU_SELECTED"
        [[ "$prefix_opt" != 0 ]] || continue
        local cid
        case $prefix_opt in
          1) ask "CID hash: " _hash; cid="/ipfs/$_hash" ;;
          2) ask "IPNS name or hash: " _hash; cid="/ipns/$_hash" ;;
          *) ask "Full path: " cid ;;
        esac
        echo
        if ! ui_menu_select 'Content Type' 0 '' 1 'File' 2 'Directory' 0 'Cancel'; then continue; fi
        cp_type="$MENU_SELECTED"
        [[ "$cp_type" != 0 ]] || continue
        echo "${CYAN}  Navigate to destination directory in MFS:${RESET}"
        seleccionar_mfs_origen
        [ -z "$MFS_ORIGEN" ] && pause && continue
        local dir_dest="$MFS_ORIGEN"
        local stat_type
        stat_type=$(api_json "files/stat?arg=$(urlencode "$dir_dest")" \
          | jq -r '.Type // "file"' 2>/dev/null)
        [ "$stat_type" != "directory" ] && dir_dest=$(dirname "$dir_dest")
        [[ "$dir_dest" != /* ]] && dir_dest="/$dir_dest"
        dir_dest="${dir_dest//\/\//\/}"
        if [[ "$cp_type" == "1" ]]; then
          ask "File name (with extension): " dest_name
        else
          ask "Directory name: " dest_name
        fi
        local dest_final
        [ "$dir_dest" = "/" ] \
          && dest_final="/$dest_name" \
          || dest_final="${dir_dest%/}/$dest_name"
        rpc_mutate "files/cp?arg=$(urlencode "$cid")&arg=$(urlencode "$dest_final")" && echo "${GREEN}✅ Copied to MFS: $dest_final${RESET}"
        pause ;;

      4)
        echo "${CYAN}  Select source in MFS:${RESET}"
        seleccionar_mfs_origen
        [ -z "$MFS_ORIGEN" ] && pause && continue
        local src_path="$MFS_ORIGEN"
        local src_name
        src_name=$(basename "$src_path")
        echo "${CYAN}  Select destination in MFS:${RESET}"
        seleccionar_mfs "$src_name"
        [ -z "$MFS_SELECCIONADO" ] && pause && continue
        dual_rpc_move "$src_path" "$MFS_SELECCIONADO" && echo "${GREEN}✅ Moved: $src_path → $MFS_SELECCIONADO${RESET}"
        pause ;;

      5)
        local _last_mfs="/"
        while true; do
          echo "${CYAN}  Select file or directory to delete:${RESET}"
          seleccionar_mfs_origen "$_last_mfs"
          [ -z "$MFS_ORIGEN" ] && break
          _last_mfs=$(dirname "$MFS_ORIGEN")
          [ -z "$_last_mfs" ] && _last_mfs="/"
          echo "${RED}⚠️  About to delete: $MFS_ORIGEN${RESET}"
          if ui_confirm_inline "Delete the selected MFS entry?"; then
            local item_type
            item_type=$(api_json "files/stat?arg=$(urlencode "$MFS_ORIGEN")" \
              | jq -r '.Type // "file"' 2>/dev/null)
            case "$item_type" in
              directory) dual_rpc_remove "$MFS_ORIGEN" 1 && echo "${GREEN}✅ Deleted: $MFS_ORIGEN${RESET}" ;;
              file) dual_rpc_remove "$MFS_ORIGEN" 0 && echo "${GREEN}✅ Deleted: $MFS_ORIGEN${RESET}" ;;
              *) printf '[ERROR] Could not verify the MFS entry.\n' >&2 ;;
            esac
          else
            echo "${YELLOW}Cancelled.${RESET}"
          fi
          echo
          ask "Delete another item? (y/n): " _again
          [[ "$_again" =~ ^[Yy]$ ]] || break
        done
        pause ;;

      6)
        seleccionar_mfs_origen
        [ -z "$MFS_ORIGEN" ] && pause && continue
        ui_show_result 'MFS Path Information' apij "files/stat?arg=$(urlencode "$MFS_ORIGEN")" ;;

      7)
        seleccionar_mfs_origen
        [ -z "$MFS_ORIGEN" ] && pause && continue
        api "files/read?arg=$(urlencode "$MFS_ORIGEN")"
        echo; pause ;;

      8)
        ask "Path to flush (Enter = /): " path
        path="${path:-/}"
        apij "files/flush?arg=$(urlencode "$path")"
        pause ;;

      0) break ;;
      *) echo "${RED}Invalid option${RESET}"; sleep 1 ;;
    esac
  done
}
