#!/bin/bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/forms.sh"

PROFILE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/ipfs-http-cli/profiles"
ACTIVE_PROFILE=default
IPFS_GATEWAY_URL=''

gateway_url_valid() {
  local pattern='^https://(\[[A-Za-z0-9:.%_-]+\]|[A-Za-z0-9._-]+)(:[0-9]+)?(/[A-Za-z0-9._~/-]*)?$'
  [[ "$1" =~ $pattern ]]
}

profile_load_gateway() {
  local file="$PROFILE_DIR/$1.gateway" gateway
  IPFS_GATEWAY_URL=''
  [[ -f "$file" && ! -L "$file" && -O "$file" ]] || return 0
  IFS= read -r gateway < "$file" || return 0
  if gateway_url_valid "$gateway"; then IPFS_GATEWAY_URL="${gateway%/}"; fi
}

profile_save_gateway() (
  umask 077
  local name="$1" gateway="$2" stage
  profile_file "$name" >/dev/null || return 1
  [[ -z "$gateway" ]] || gateway_url_valid "$gateway" || return 1
  mkdir -p -- "$PROFILE_DIR" || return 1
  [[ -d "$PROFILE_DIR" && -O "$PROFILE_DIR" && ! -L "$PROFILE_DIR" ]] || return 1
  chmod 700 -- "$PROFILE_DIR" || return 1
  stage=$(mktemp -- "$PROFILE_DIR/.gateway.XXXXXXXX") || return 1
  trap 'rm -f -- "$stage"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  printf '%s\n' "${gateway%/}" > "$stage" || return 1
  mv -T -- "$stage" "$PROFILE_DIR/$name.gateway"
)

config_valid() {
  local authority_pattern='^https?://(\[[A-Za-z0-9:.%_-]+\]|[A-Za-z0-9._-]+)(:[0-9]+)?(/[A-Za-z0-9._~%/-]*)?$'
  [[ "$IPFS_API_URL" =~ $authority_pattern && -n "$IPFS_USER" &&
     "$IPFS_USER" != *:* && -n "$IPFS_PASS" &&
     "$IPFS_USER$IPFS_PASS" != *[[:cntrl:]]* ]]
}

# Match Bash's literal escapes inside double quotes without expanding any data.
config_unquote() {
  local LC_ALL=C value="$1" char next i
  for ((i=0; i<${#value}; i++)); do
    char="${value:i:1}"
    next="${value:i+1:1}"
    if [[ "$char" == $'\x5c' ]]; then
      case "$next" in '"'|$'\x5c'|'$'|$'\x60') char="$next"; ((i+=1)) ;; esac
    fi
    printf '%s' "$char"
  done
}

config_literal_line() {
  local LC_ALL=C key="$1" value="$2" char i
  printf '%s="' "$key"
  for ((i=0; i<${#value}; i++)); do
    char="${value:i:1}"
    case "$char" in '"'|$'\x5c'|'$'|$'\x60') printf '%s' $'\x5c' ;; esac
    printf '%s' "$char"
  done
  printf '"\n'
}

# Accept the original KEY="value" configuration without sourcing it.
config_read() {
  local file="$1" line key value first=''
  local -A values=()
  local assignment='^[[:space:]]*(export[[:space:]]+)?(IPFS_API_URL|IPFS_USER|IPFS_PASS)[[:space:]]*=(.*)$'
  local double_quoted='^"(.*)"[[:blank:]]*(#.*)?$'
  local single_quoted="^'(.*)'[[:blank:]]*(#.*)?$"
  [[ -f "$file" && ! -L "$file" && -O "$file" ]] || return 1
  chmod 600 -- "$file" || return 1
  IFS= read -r first < "$file" || :
  if [[ "$first" =~ ^[[:space:]]*\{ ]]; then
    if ! jq -es 'length == 1 and (.[0] | type == "object" and
        ([.IPFS_API_URL, .IPFS_USER, .IPFS_PASS] |
          all(.[]; type == "string" and length > 0 and
            (explode | all(.[]; . >= 32 and . != 127)))))' "$file" >/dev/null; then
      return 1
    fi
    values[IPFS_API_URL]=$(jq -r .IPFS_API_URL "$file") || return 1
    values[IPFS_USER]=$(jq -r .IPFS_USER "$file") || return 1
    values[IPFS_PASS]=$(jq -r .IPFS_PASS "$file") || return 1
  else
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%$'\r'}"
      if [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]]; then continue; fi
      [[ "$line" =~ $assignment ]] || return 1
      key="${BASH_REMATCH[2]}"
      value="${BASH_REMATCH[3]}"
      if [[ "$value" =~ $double_quoted ]]; then
        value=$(config_unquote "${BASH_REMATCH[1]}")
      elif [[ "$value" =~ $single_quoted ]]; then
        value="${BASH_REMATCH[1]}"
      elif [[ ! "$value" =~ ^[^[:space:]\'\"]+$ ]]; then
        return 1
      fi
      values[$key]="$value"
    done < "$file"
  fi
  local IPFS_API_URL="${values[IPFS_API_URL]:-}" IPFS_USER="${values[IPFS_USER]:-}" IPFS_PASS="${values[IPFS_PASS]:-}"
  config_valid || return 1
  CONFIG_URL="$IPFS_API_URL" CONFIG_USER="$IPFS_USER" CONFIG_PASS="$IPFS_PASS"
}

config_activate() {
  IPFS_API_URL="$CONFIG_URL" IPFS_USER="$CONFIG_USER" IPFS_PASS="$CONFIG_PASS"
  unset CONFIG_URL CONFIG_USER CONFIG_PASS
}

config_save() (
  umask 077
  local file="$1" stage
  stage=$(mktemp -- "${file}.XXXXXXXX") || return 1
  trap 'rm -f -- "$stage"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' HUP TERM
  if [[ "$file" == "$CONFIG_FILE" ]]; then
    # Preserve the format shared with the standalone CLI.
    {
      config_literal_line IPFS_API_URL "$IPFS_API_URL"
      config_literal_line IPFS_USER "$IPFS_USER"
      config_literal_line IPFS_PASS "$IPFS_PASS"
    } > "$stage" || return 1
  else
    printf '%s\0' "$IPFS_API_URL" "$IPFS_USER" "$IPFS_PASS" |
      jq -Rs 'split("\u0000") | {IPFS_API_URL:.[0], IPFS_USER:.[1], IPFS_PASS:.[2]}' > "$stage" || return 1
  fi
  if [[ "${2:-replace}" == create ]]; then
    ln -T -- "$stage" "$file" || return 1
  else
    mv -T -- "$stage" "$file" || return 1
  fi
)

prompt_for_credentials() {
  local raw_url username password
  ui_form_header 'RPC Credentials' 'Enter saves the field | Esc cancels'
  ui_read_field 'RPC URL or domain: ' raw_url || return 1
  [[ -n "$raw_url" ]] || return 1
  [[ "$raw_url" == *://* ]] || raw_url="https://$raw_url"
  ui_read_field 'Username: ' username || return 1
  ui_read_field 'Password: ' password true || return 1
  CONFIG_URL="${raw_url%/}" CONFIG_USER="$username" CONFIG_PASS="$password"
  local IPFS_API_URL="$CONFIG_URL" IPFS_USER="$CONFIG_USER" IPFS_PASS="$CONFIG_PASS"
  if ! config_valid; then
    unset CONFIG_URL CONFIG_USER CONFIG_PASS
    printf '[ERROR] Invalid RPC URL or credentials.\n' >&2
    return 1
  fi
}

profile_file() {
  if [[ "$1" == default ]]; then printf '%s\n' "$CONFIG_FILE"
  elif [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$ ]]; then
    printf '%s/%s.conf\n' "$PROFILE_DIR" "$1"
  else return 1
  fi
}

load_config() {
  local name="${1:-default}" allow_prompt="${2:-false}" file
  file=$(profile_file "$name") || return 1
  if config_read "$file"; then
    config_activate
  elif [[ "$name" == default && "$allow_prompt" == true && ! -e "$file" && ! -L "$file" && -t 0 ]]; then
    printf 'No default connection configured.\n'
    prompt_for_credentials || return 1
    config_activate
    config_save "$file" create || return 1
  else
    printf '[ERROR] Could not read a valid, owned configuration for profile %s.\n' "$name" >&2
    return 1
  fi
  ACTIVE_PROFILE="$name"
  profile_load_gateway "$name"
}
