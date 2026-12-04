# ══════════════════════════════════════════════
#  6. REPOSITORY
# ══════════════════════════════════════════════
repository_refs_output() (
  set -o pipefail
  local rpc_allow_empty=true
  api_json 'refs/local' | jq -r '.Ref'
)

repo_gc_output() (
  set -o pipefail
  local rpc_deadline="${IPFS_HTTP_TRANSFER_TIMEOUT:-3600}"
  local rpc_allow_empty=true
  api_json 'repo/gc' | jq -r '
    if (.Error // "") != "" then error("Kubo reported a GC error")
    elif .Key then "Removed: \(.Key["/"])" else empty end'
)

menu_repo() {
  while true; do
    if ! ui_menu_select 'Repository' 1 "$IPFS_API_URL" \
      1 'Repository stats' '!2' 'Garbage collection (repo gc)' \
      3 'Verify integrity' 4 'List local CIDs' 0 'Back'; then return; fi
    opt="$MENU_SELECTED"
    case $opt in
      1) ui_show_result 'Repository Statistics' apij "repo/stat?human=true" ;;
      2)
        echo "${RED}⚠️  This will remove unpinned blocks with no MFS reference${RESET}"
        if ui_confirm_inline "Run garbage collection?"; then
          echo "${YELLOW}Running GC...${RESET}"
          if repo_gc_output; then
            echo "${GREEN}✅ GC complete${RESET}"
          else
            printf '[ERROR] GC did not complete cleanly. Some blocks may already have been removed.\n' >&2
          fi
        fi
        pause ;;
      3)
        echo "${YELLOW}Verifying repository integrity...${RESET}"
        ui_show_result 'Repository Integrity' apij "repo/verify" ;;
      4)
        echo "${YELLOW}Local CIDs:${RESET}"
        ui_show_result 'Local CIDs' repository_refs_output ;;
      0) break ;;
      *) echo "${RED}Invalid option${RESET}"; sleep 1 ;;
    esac
  done
}
