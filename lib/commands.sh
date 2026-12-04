#!/bin/bash

cli_usage() {
  cat <<'HELP'
Usage: bash main.sh [--profile NAME] [COMMAND]

Without a command, open the interactive menu.
Commands (JSON on stdout):
  status                       Node identity and Kubo version
  mfs ls [PATH]                List an MFS directory (default /)
  mfs stat PATH                Inspect an MFS path
  pins [NAME]                  List pins, optionally filtering by name
  --help                       Show this help

Exit codes: 0 success, 1 configuration or RPC failure, 2 invalid arguments.
HELP
}

cli_run() {
  local profile="$1" endpoint='' first second
  shift
  case "$1" in
    --help|-h)
      [[ $# == 1 ]] || { cli_usage >&2; return 2; }
      cli_usage
      return ;;
    status) [[ $# == 1 ]] && endpoint=status ;;
    mfs)
      case "${2:-}" in
        ls)
          if (( $# == 2 )) || { (( $# == 3 )) && [[ "$3" == /* ]]; }; then
            endpoint="files/ls?long=true&arg=$(urlencode "${3:-/}")"
          fi ;;
        stat)
          if (( $# == 3 )) && [[ "$3" == /* ]]; then
            endpoint="files/stat?arg=$(urlencode "$3")"
          fi ;;
      esac ;;
    pins)
      if (( $# <= 2 )); then
        endpoint='pin/ls?names=true'
        [[ -z "${2:-}" ]] || endpoint+="&name=$(urlencode "$2")"
      fi ;;
  esac
  if [[ -z "$endpoint" ]]; then cli_usage >&2; return 2; fi
  if ! command -v jq >/dev/null || ! command -v curl >/dev/null; then
    printf '[ERROR] This command requires curl and jq.\n' >&2
    return 1
  fi
  load_config "$profile" || return 1
  if [[ "$endpoint" == status ]]; then
    first=$(api_json id) && second=$(api_json version) || return 1
    printf '%s\n%s\n' "$first" "$second" |
      jq -es 'select(length == 2 and (.[0].ID | type == "string") and (.[1].Version | type == "string"))
        | {id:.[0].ID, version:.[1].Version, node:.[0]}' || return 1
  else
    api_json "$endpoint" || return 1
  fi
}
