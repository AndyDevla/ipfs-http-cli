#!/bin/bash

ADD_DEFAULTS="preserve-mode=true&preserve-mtime=true&cid-version=1"

urlencode() {
  local LC_ALL=C s="$1" out="" i c
  for (( i=0; i<${#s}; i++ )); do
    c="${s:i:1}"
    case "$c" in
      [a-zA-Z0-9/._~:-]) out+="$c" ;;
      *) printf -v c '%%%02X' "'$c"; out+="$c" ;;
    esac
  done
  printf '%s' "$out"
}

# curl configuration values are escaped as data. Keep Basic credentials out of argv.
rpc_config_line() {
  local option="$1" value="$2"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="${value//$'\r'/\\r}"
  value="${value//$'\n'/\\n}"
  value="${value//$'\t'/\\t}"
  value="${value//$'\v'/\\v}"
  printf '%s = "%s"\n' "$option" "$value"
}

rpc_print_error() {
  local message
  # Binary error bodies and unsuccessful connections may have no JSON message.
  message=$(head -c 8192 -- "$1" | jq -r 'objects | .Message | strings' 2>/dev/null)
  [[ -n "$message" ]] || return 0
  message="${message//"$IPFS_USER:$IPFS_PASS"/[redacted]}"
  [[ -z "$IPFS_PASS" ]] || message="${message//"$IPFS_PASS"/[redacted]}"
  printf '[ERROR] %s\n' "$(printf '%s' "$message" | LC_ALL=C tr -cd '[:print:]')" >&2
}

rpc_request() (
  umask 077
  local endpoint="$1" output="$2"
  shift 2
  local command_path="${endpoint%%\?*}"
  if [[ ! "$command_path" =~ ^[a-zA-Z0-9_-]+(/[a-zA-Z0-9_-]+)*$ ||
        "$endpoint" == *[[:cntrl:]]* ]]; then
    printf '[ERROR] Expected an RPC endpoint relative to /api/v0/.\n' >&2
    return 1
  fi
  local work pid='' status=0 http_code size=0 high_water=0 last_advance=$SECONDS
  local percent='' meter elapsed
  local -a display=(--silent)
  local deadline="${rpc_deadline:-30}"
  work=$(mktemp -d "${TMPDIR:-/tmp}/ipfs-http-rpc.XXXXXXXX") || return 1
  trap 'if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi
        rm -rf -- "$work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  if [[ "${rpc_progress:-}" == upload ]]; then display=(--progress-bar); fi
  rpc_config_line user "$IPFS_USER:$IPFS_PASS" > "$work/auth" || return 1
  curl -q --config "$work/auth" --globoff --proto '=http,https' --request POST \
    "${display[@]}" --stderr "$work/curl-log" \
    --connect-timeout 10 --max-time "$deadline" --speed-limit 1 --speed-time 120 \
    --dump-header "$work/headers" \
    --output "$output" --write-out '%{http_code}' "$@" \
    --url "${IPFS_API_URL%/}/api/v0/$endpoint" > "$work/status" &
  pid=$!
  if [[ -n "${rpc_progress:-}" ]]; then
    while kill -0 "$pid" 2>/dev/null; do
      if [[ "$rpc_progress" == upload && -s "$work/curl-log" ]]; then
        meter=$(tail -c 1024 -- "$work/curl-log" | tr '\r' '\n' |
          sed -nE 's/.* ([0-9]+(\.[0-9]+)?)%[[:space:]]*$/\1/p' | tail -n 1)
        if [[ -n "$meter" && "$meter" != "$percent" ]]; then
          dual_panel_transfer_progress_percent "$rpc_action" "$meter"
          percent="$meter"
        fi
      elif [[ "$rpc_progress" == download && -f "$output" ]]; then
        size=$(stat -c '%s' -- "$output") || size=0
        if (( size > high_water )); then
          high_water=$size
          last_advance=$SECONDS
        fi
        elapsed=$((SECONDS-last_advance))
        # The TAR has headers and padding. Keep 100% for the committed result.
        size=$high_water
        if (( rpc_total > 0 && size > rpc_total )); then size=$rpc_total; fi
        dual_panel_transfer_progress_write "$rpc_action" "$size" "$rpc_total" download "$elapsed"
      fi
      sleep 0.15
    done
  fi
  wait "$pid" || status=$?
  pid=''
  if (( status != 0 )); then
    case "$status" in
      6) printf '[ERROR] Could not resolve the RPC host.\n' >&2 ;;
      7) printf '[ERROR] Could not connect to the RPC host.\n' >&2 ;;
      28) printf '[ERROR] The RPC request timed out.\n' >&2 ;;
      35|51|60|77) printf '[ERROR] TLS handshake or certificate validation failed (curl %s).\n' "$status" >&2 ;;
      *) printf '[ERROR] RPC transport failed (curl %s).\n' "$status" >&2 ;;
    esac
    return 1
  fi
  http_code=$(<"$work/status")
  if [[ "$http_code" != 200 ]]; then
    case "$http_code" in
      401|403) printf '[ERROR] RPC authentication or access denied (HTTP %s).\n' "$http_code" >&2 ;;
      *) printf '[ERROR] RPC returned HTTP %s.\n' "${http_code:-unknown}" >&2 ;;
    esac
    rpc_print_error "$output"
    return 1
  fi
  # Kubo can report a late failure after sending a 200 response.
  if LC_ALL=C grep -qiE '^X-Stream-Error:[[:blank:]]*[^[:space:]]' "$work/headers"; then
    printf '[ERROR] Kubo reported an error during the response stream.\n' >&2
    return 1
  fi
  if [[ -n "${rpc_media_type:-}" ]] &&
     ! awk -v expected="$rpc_media_type" '
       /^HTTP\// { media = "" }
       tolower($1) == "content-type:" { media = tolower($2); sub(/[;\r].*$/, "", media) }
       END { exit media != expected }
     ' "$work/headers"; then
    printf '[ERROR] Unexpected response content type.\n' >&2
    return 1
  fi
)

api() (
  local endpoint="$1" body
  shift
  body=$(mktemp "${TMPDIR:-/tmp}/ipfs-http-json.XXXXXXXX") || return 1
  trap 'rm -f -- "$body"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  rpc_request "$endpoint" "$body" "$@" || return 1
  cat -- "$body"
)

rpc_mutate() (
  local endpoint="$1" body
  body=$(mktemp "${TMPDIR:-/tmp}/ipfs-http-mutation.XXXXXXXX") || return 1
  trap 'rm -f -- "$body"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  rpc_request "$endpoint" "$body" || return 1
  # The MFS mutations used by the explorer return an empty body on success.
  if [[ -n "$(tr -d '[:space:]' < "$body")" ]]; then
    printf '[ERROR] Unexpected response from the MFS operation.\n' >&2
    return 1
  fi
)


# Validate the entire JSON stream before printing any result. Raw/binary
# endpoints continue to use api or rpc_request.
api_json() {
  local reply
  reply=$(api "$@") || return 1
  if [[ -z "$reply" && "${rpc_allow_empty:-false}" == true ]]; then
    return 0
  fi
  if [[ -z "$reply" ]]; then
    printf '[ERROR] Kubo returned no JSON.\n' >&2
    return 1
  fi
  if ! jq -es 'length > 0 and all(.[]; if type == "object" then
      ((has("Message") and (has("Code") or .Type == "error")) | not)
      else true end)' <<< "$reply" >/dev/null 2>&1; then
    printf '[ERROR] Invalid response or error in the Kubo JSON stream.\n' >&2
    return 1
  fi
  printf '%s\n' "$reply"
}

apij() {
  local reply rpc_allow_empty=false
  case "${1%%\?*}" in
    pin/verify|repo/verify|routing/findprovs) rpc_allow_empty=true ;;
  esac
  reply=$(api_json "$@") || return 1
  [[ -n "$reply" ]] || return 0
  jq . <<< "$reply"
}

# Some custom endpoints return plain text or no body.
api_custom_output() {
  local endpoint="$1"
  local reply
  reply=$(api "$endpoint") || return 1
  [[ -n "$reply" ]] || return 0
  if jq -e 'true' <<< "$reply" >/dev/null 2>&1; then
    if jq -es 'any(.[]; type == "object" and has("Message") and (has("Code") or .Type == "error"))' \
        <<< "$reply" >/dev/null; then
      printf '[ERROR] Kubo reported an RPC error.\n' >&2
      return 1
    fi
    jq . <<< "$reply"
  else
    printf '%s\n' "$reply"
  fi
}
