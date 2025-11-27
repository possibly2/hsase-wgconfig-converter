#!/bin/sh
# Harmony SASE WireGuard Config Converter v0.2
# Create a WireGuard client config from a CONFIG_* shell snippet read on STDIN.
# POSIX sh; no bashisms.

set -eu

out_file="wg-import.conf"
keepalive="25"     # default PersistentKeepalive (seconds)
dns=""             # optional; comma- or space-separated
mtu="1492"         # optional
preshared=""       # optional PSK

# QR code options
qr_file=""         # QR code output file
qr_terminal=0      # display QR code in terminal
qr_size="256"      # QR code image size

# API options
api_key=""         # Harmony SASE API key
access_token=""    # OAuth access token (obtained from API key)
api_region="eu"    # API region (default to EU)
create_tunnel=0    # interactive tunnel creation mode
delete_tunnel=0    # interactive tunnel deletion mode
get_tunnel_config=0  # interactive download mode
debug_api=0        # enable API debugging
config_file="harmony-sase.conf"  # config file path

# Optional CLI overrides
opt_priv=""
opt_pub=""
opt_addr=""
opt_allowed=""      # now accumulates and is merged with CONFIG_allowedIP
opt_endpoint=""
opt_port=""
opt_ifname=""

# Parsed config variables from STDIN or API
cfg_priv=""
cfg_pub=""
cfg_addr=""
cfg_allowed=""
cfg_endpoint=""
cfg_port=""
cfg_ifname=""

temp_files=""

# --------------------------------------------------
# Helper functions
# --------------------------------------------------

log_debug() {
  if [ "$debug_api" = "1" ]; then
    printf "DEBUG: %s\n" "$1" >&2
  fi
}

log_debug_block() {
  if [ "$debug_api" = "1" ]; then
    label="$1"
    shift
    printf "DEBUG: %s\n" "$label" >&2
    if [ $# -gt 0 ] && [ -n "$1" ]; then
      printf "%s" "$1" | while IFS= read -r line; do
        printf "DEBUG> %s\n" "$line" >&2
      done
    fi
  fi
}

register_temp_file() {
  file_path="$1"
  if [ -n "$file_path" ]; then
    temp_files="${temp_files}${temp_files:+ }$file_path"
  fi
}

cleanup_temp_files() {
  set +e
  for file_path in $temp_files; do
    if [ -n "$file_path" ]; then
      rm -f -- "$file_path"
    fi
  done
  set -e
}

trap cleanup_temp_files EXIT INT TERM

# API helper functions
get_access_token() {
   if [ -z "$api_key" ]; then
     echo "ERROR: API key required for authentication. Use --api-key option." >&2
     return 1
   fi

  # Set auth base URL (different from API base URL)
  case "$api_region" in
    us) auth_base_url="https://api.perimeter81.com/api/v1" ;;
    eu) auth_base_url="https://api.eu.sase.checkpoint.com/api/v1" ;;
    *)  auth_base_url="https://api.${api_region}.sase.checkpoint.com/api/v1" ;;
  esac

  log_debug "Getting access token from ${auth_base_url}/auth/authorize"

  # Make authorization request
  auth_response=$(curl -s -w "HTTPSTATUS:%{http_code}" -X POST \
    -H 'Content-Type: application/json' \
    -d "{\"grantType\":\"api_key\",\"apiKey\":\"$api_key\"}" \
    "${auth_base_url}/auth/authorize")

  auth_http_status=$(echo "$auth_response" | tr -d '\n' | sed -e 's/.*HTTPSTATUS://')
  auth_response_body=$(echo "$auth_response" | sed -e 's/HTTPSTATUS:.*//g')

  redacted_auth_body="<redacted>"
  if command -v jq >/dev/null 2>&1; then
    redacted_auth_body=$(printf "%s" "$auth_response_body" | jq '
      if .data? then
        .data.accessToken? = "***"
        | .data.refreshToken? = "***"
      else
        .
      end
    ' 2>/dev/null || printf "%s" "$auth_response_body")
  fi
  log_debug "Auth HTTP Status: $auth_http_status"
  log_debug_block "Auth Response (tokens redacted)" "$redacted_auth_body"

  if [ "$auth_http_status" != "200" ]; then
    echo "ERROR: Failed to obtain access token (HTTP $auth_http_status)" >&2
    echo "Response: $auth_response_body" >&2
    echo "HINT: Verify your API key is valid and has the correct permissions" >&2
    return 1
  fi

  # Extract access token from response
  # Try jq first, fall back to sed if jq not available
  # Require jq for JSON parsing
  if ! command -v jq >/dev/null 2>&1; then
    echo "ERROR: jq is required for API operations. Please install jq." >&2
    return 1
  fi
  access_token=$(echo "$auth_response_body" | jq -r '.data.accessToken')
  access_token=$(printf "%s" "$access_token" | tr -d '\r\n')

  if [ -z "$access_token" ] || [ "$access_token" = "null" ]; then
    echo "ERROR: Failed to extract access token from response" >&2
    echo "Response: $auth_response_body" >&2
    return 1
  fi

  log_debug "Obtained access token successfully"

  return 0
}

api_call() {
  method="$1"
  endpoint="$2"
  data="$3"

  # Set base URL based on region
  case "$api_region" in
    us) base_url="https://api.perimeter81.com/api/rest" ;;
    eu) base_url="https://api.eu.sase.checkpoint.com/api/rest" ;;
    *)  base_url="https://api.${api_region}.sase.checkpoint.com/api/rest" ;;
  esac

  max_attempts=2
  attempt=1

  while [ "$attempt" -le "$max_attempts" ]; do
    if [ -z "$access_token" ]; then
      if ! get_access_token; then
        return 1
      fi
    fi

    if ! command -v curl >/dev/null 2>&1; then
      echo "ERROR: curl is required for API operations" >&2
      return 1
    fi

    log_debug "API request ($attempt/$max_attempts): $method ${base_url}${endpoint}"
    if [ -n "$data" ]; then
      log_debug_block "Request Payload" "$data"
    fi

    set -- -s -w "HTTPSTATUS:%{http_code}" -X "$method"
    set -- "$@" -H "Authorization: Bearer $access_token"
    set -- "$@" -H "Content-Type: application/json"
    set -- "$@" -H "Accept: application/json"
    if [ -n "$data" ]; then
      set -- "$@" -d "$data"
    fi
    set -- "$@" "${base_url}${endpoint}"

    response=$(curl "$@")
    http_status=$(echo "$response" | tr -d '\n' | sed -e 's/.*HTTPSTATUS://')
    response_body=$(echo "$response" | sed -e 's/HTTPSTATUS:.*//g')

    log_debug "API response status: $http_status"
    log_debug_block "API response body" "$response_body"

    if [ "$http_status" -lt 400 ]; then
      echo "$response_body"
      return 0
    fi

    if [ "$http_status" = "401" ] && [ -n "$api_key" ]; then
      echo "Token expired or invalid. Refreshing..." >&2
      if ! get_access_token; then
        echo "ERROR: Unable to refresh access token" >&2
        return 1
      fi
      attempt=$((attempt + 1))
      continue
    fi

    case "$http_status" in
      408|409|429|5*)
        if [ "$attempt" -lt "$max_attempts" ]; then
          echo "Warning: HTTP $http_status from ${base_url}${endpoint}. Retrying in 2s..." >&2
          sleep 2
          attempt=$((attempt + 1))
          continue
        fi
        ;;
    esac

    echo "ERROR: API request failed with status $http_status" >&2
    echo "Endpoint: ${base_url}${endpoint}" >&2
    echo "Response: $response_body" >&2

    case "$http_status" in
      401)
        echo "HINT: Verify Authorization header / token scopes (network:read / network:write)." >&2
        ;;
      403)
        echo "HINT: Forbidden. Check API key permissions." >&2
        ;;
      404)
        echo "HINT: Check region (${api_region}) and resource IDs." >&2
        ;;
      422)
        echo "HINT: Payload validation failed." >&2
        ;;
      429)
        echo "HINT: Too many requests. Slow down and retry later." >&2
        ;;
      5*)
        echo "HINT: Server-side error. Retry later or contact Harmony SASE support." >&2
        ;;
      *)
        echo "HINT: Check network connectivity and API endpoint availability." >&2
        ;;
    esac
    return 1
  done

  echo "ERROR: API request failed after $max_attempts attempts" >&2
  return 1
}

# Verify API key and connectivity
verify_api_access() {
  echo "Verifying API access..."

  if [ -z "$api_key" ]; then
    echo "ERROR: API key required. Use --api-key option or set API_KEY in config file." >&2
    return 1
  fi

  # Get or set access token
  if ! get_access_token; then
    echo "ERROR: Failed to obtain access token" >&2
    return 1
  fi

  echo "✓ Access token ready"

  # Test basic connectivity with networks endpoint
  if ! response=$(api_call "GET" "/v2.1/networks?limit=1" ""); then
    echo "ERROR: Cannot connect to Harmony SASE API" >&2
    echo "Possible causes:" >&2
    echo "  - Network connectivity issues" >&2
    echo "  - Invalid API region: $api_region" >&2
    echo "  - Firewall blocking API access" >&2
    return 1
  fi

  echo "✓ API connectivity verified"

  # Test authentication with a simple read operation
  if ! response=$(api_call "GET" "/v2.1/networks/regions" ""); then
    echo "ERROR: API authentication failed" >&2
    echo "Possible causes:" >&2
    echo "  - Invalid or expired API key" >&2
    echo "  - Insufficient API permissions" >&2
    return 1
  fi

  echo "✓ API authentication verified"
  echo "✓ API access confirmed - ready to proceed"
  return 0
}

# Interactive menu functions
select_from_list() {
    prompt="$1"
    shift

    # Count options
    num_options=0
    for item in "$@"; do
        num_options=$((num_options + 1))
    done

    # If only one option, select it automatically
    if [ "$num_options" -eq 1 ]; then
        echo "$prompt" >&2
        echo "1) $1" >&2
        echo "Auto-selecting the only available option." >&2
        echo "$1"
        return 0
    fi

    echo "$prompt" >&2
    echo >&2

    i=1
    for item in "$@"; do
       echo "$i) $item" >&2
       i=$((i + 1))
    done

    echo >&2

 printf "Select option (1-%d): " $((i - 1)) >&2
 choice=""
 read -r choice

   if [ "$choice" -ge 1 ] 2>/dev/null && [ "$choice" -lt "$i" ]; then
     # Get the nth argument (1-indexed)
     eval "echo \"\$$choice\""
   else
     echo "ERROR: Invalid selection"
     return 1
     fi
}

# Normalize CSV string (convert spaces/commas to comma-separated, trim)
normalize_csv() {
    printf "%s" "$1" | tr ',\n' '  ' | tr -s ' ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | tr ' ' ','
}

sanitize_allowed_ips() {
  printf "%s" "$1" | tr ',' '\n' | awk '
    {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "")
      if ($0 != "" && $0 != "0.0.0.0/0" && $0 !~ /^#/) {
        if (out != "") {
          out = out "," $0
        } else {
          out = $0
        }
      }
    }
    END {
      if (out != "") {
        print out
      }
    }
  '
}

sanitize_filename() {
  printf "%s" "$1" | tr ' ' '_' | tr -cd 'A-Za-z0-9._-'
}

# Fetch and selection helpers --------------------------------------------------

load_networks_json() {
  log_debug "Fetching available networks..."
  if ! networks_json=$(api_call "GET" "/v2.1/networks" ""); then
    return 1
  fi
  echo "$networks_json"
}

select_network_from_json() {
  json_input="$1"
  networks=$(echo "$json_input" | jq -r '
    (if type=="object" and .data then .data else . end)
    | .[]
    | select(.id and .name)
    | "\(.name) (id: \(.id))"
  ')
  if [ -z "$networks" ]; then
    echo "ERROR: No networks found or failed to parse network list" >&2
    return 1
  fi
  old_IFS="$IFS"
  IFS='
'
  set --
  for line in $networks; do
    set -- "$@" "$line"
  done
  IFS="$old_IFS"
  if ! selection=$(select_from_list "Available Networks:" "$@") || [ -z "$selection" ]; then
    return 1
  fi
  printf "%s" "$selection" | sed -n 's/.*id:[[:space:]]*\([^)]*\)).*/\1/p'
}

select_region_from_json() {
  json_input="$1"
  network_id="$2"
  regions=$(echo "$json_input" | jq -r --arg nid "$network_id" '
    (if type=="object" and .data then .data else . end)
    | .[]
    | select(.id == $nid)
    | .regions[]?
    | select(.id and .name)
    | "\(.name) (id: \(.id))"
  ')
  if [ -z "$regions" ]; then
    echo "ERROR: No regions found for network $network_id" >&2
    return 1
  fi
  old_IFS="$IFS"
  IFS='
'
  set --
  for line in $regions; do
    set -- "$@" "$line"
  done
  IFS="$old_IFS"
  if ! selection=$(select_from_list "Available Regions:" "$@") || [ -z "$selection" ]; then
    return 1
  fi
  printf "%s" "$selection" | sed -n 's/.*id:[[:space:]]*\([^)]*\)).*/\1/p'
}

select_gateway_from_json() {
  json_input="$1"
  network_id="$2"
  region_id="$3"
  gateways=$(echo "$json_input" | jq -r --arg nid "$network_id" --arg rid "$region_id" '
    (if type=="object" and .data then .data else . end)
    | .[]
    | select(.id == $nid)
    | .regions[]?
    | select(.id == $rid)
    | .instances[]?
    | select(.id and .dns)
    | "\(.dns) (\(.ip))"
  ')
  if [ -z "$gateways" ]; then
    echo "ERROR: No gateways found for selected network/region" >&2
    return 1
  fi
  old_IFS="$IFS"
  IFS='
'
  set --
  for line in $gateways; do
    set -- "$@" "$line"
  done
  IFS="$old_IFS"
  if ! selection=$(select_from_list "Available Gateways:" "$@") || [ -z "$selection" ]; then
    return 1
  fi
  printf "%s" "$selection" | sed 's/ (.*)//'
}

list_wireguard_tunnels() {
  json_input="$1"
  network_id="$2"
  echo "$json_input" | jq -r --arg nid "$network_id" '
    (if type=="object" and .data then .data else . end)
    | .[]
    | select(.id == $nid)
    | .regions[]? as $region
    | $region.instances[]? as $instance
    | $instance.tunnels[]? as $tunnel
    | select($tunnel.type == "connector" and ($tunnel.id // empty) != "")
    | {
        id: ($tunnel.id // ""),
        name: ($tunnel.interfaceName // $tunnel.name // "WireGuard Tunnel"),
        region: ($region.name // $region.id // "unknown"),
        gateway: ($instance.dns // $instance.id // "unknown")
      }
    | "\(.id)\t\(.name) (Region: \(.region), Gateway: \(.gateway))"
  '
}

# Fetch and selection helpers --------------------------------------------------

load_networks_json() {
  log_debug "Fetching available networks..."
  if ! networks_json=$(api_call "GET" "/v2.1/networks" ""); then
    return 1
  fi
  echo "$networks_json"
}

select_network_from_json() {
  json_input="$1"
  networks=$(echo "$json_input" | jq -r '
    (if type=="object" and .data then .data else . end)
    | .[]
    | select(.id and .name)
    | "\(.name) (id: \(.id))"
  ')

  if [ -z "$networks" ]; then
    echo "ERROR: No networks found or failed to parse network list" >&2
    return 1
  fi

  old_IFS="$IFS"
  IFS='
'
  set --
  for line in $networks; do
    set -- "$@" "$line"
  done
  IFS="$old_IFS"

  if ! selection=$(select_from_list "Available Networks:" "$@") || [ -z "$selection" ]; then
    return 1
  fi

  printf "%s" "$selection" | sed -n 's/.*id:[[:space:]]*\([^)]*\)).*/\1/p'
}

select_region_from_json() {
  json_input="$1"
  network_id="$2"
  regions=$(echo "$json_input" | jq -r --arg nid "$network_id" '
    (if type=="object" and .data then .data else . end)
    | .[]
    | select(.id == $nid)
    | .regions[]?
    | select(.id and .name)
    | "\(.name) (id: \(.id))"
  ')

  if [ -z "$regions" ]; then
    echo "ERROR: No regions found for network $network_id" >&2
    return 1
  fi

  old_IFS="$IFS"
  IFS='
'
  set --
  for line in $regions; do
    set -- "$@" "$line"
  done
  IFS="$old_IFS"

  if ! selection=$(select_from_list "Available Regions:" "$@") || [ -z "$selection" ]; then
    return 1
  fi

  printf "%s" "$selection" | sed -n 's/.*id:[[:space:]]*\([^)]*\)).*/\1/p'
}

select_gateway_from_json() {
  json_input="$1"
  network_id="$2"
  region_id="$3"
  gateways=$(echo "$json_input" | jq -r --arg nid "$network_id" --arg rid "$region_id" '
    (if type=="object" and .data then .data else . end)
    | .[]
    | select(.id == $nid)
    | .regions[]?
    | select(.id == $rid)
    | .instances[]?
    | select(.id and .dns)
    | "\(.dns) (\(.ip))"
  ')

  if [ -z "$gateways" ]; then
    echo "ERROR: No gateways found for selected network/region" >&2
    return 1
  fi

  old_IFS="$IFS"
  IFS='
'
  set --
  for line in $gateways; do
    set -- "$@" "$line"
  done
  IFS="$old_IFS"

  if ! selection=$(select_from_list "Available Gateways:" "$@") || [ -z "$selection" ]; then
    return 1
  fi

  printf "%s" "$selection" | sed 's/ (.*)//'
}

# Ensure endpoint has the specified port (replace if present, append if not)
ensure_port() {
    host="$1"
    port="$2"
    case "$host" in
        *:*) echo "$host" | sed "s/:[^:]*$/:$port/" ;;
        *) echo "$host:$port" ;;
    esac
}

# Validate IPv4 strings (basic check for remote endpoint input)
is_valid_ipv4() {
  ip="$1"
  printf "%s" "$ip" | awk -F. '
    NF != 4 { exit 1 }
    {
      for (i = 1; i <= 4; i++) {
        if ($i !~ /^[0-9]+$/) exit 1
        if ($i < 0 || $i > 255) exit 1
      }
    }
  ' >/dev/null 2>&1
}

# Generate QR code image file (stub - requires qrencode)
generate_qr_code() {
    config="$1"
    file="$2"
    if command -v qrencode >/dev/null 2>&1; then
        echo "$config" | qrencode -o "$file" -s "$qr_size"
        echo "QR code saved to: $file"
    else
        echo "ERROR: qrencode not installed. Cannot generate QR code." >&2
    fi
}

# Display QR code in terminal (stub - requires qrencode)
display_qr_terminal() {
    config="$1"
    if command -v qrencode >/dev/null 2>&1; then
        echo "$config" | qrencode -t ANSI256
    else
        echo "ERROR: qrencode not installed. Cannot display QR code." >&2
    fi
}

# Generate WireGuard config text
generate_config_text() {
    echo "# Generated by $0 on $(date -u) (UTC)"
    [ -n "$cfg_ifname" ] && echo "# Interface name hint: $cfg_ifname"
    echo
    echo "[Interface]"
    echo "PrivateKey = $cfg_priv"
    echo "Address = $cfg_addr"
    [ -n "$dns" ] && echo "DNS = $dns"
    [ -n "$mtu" ] && echo "MTU = $mtu"
    echo
    echo "[Peer]"
    echo "PublicKey = $cfg_pub"
    echo "AllowedIPs = $cfg_allowed"
    echo "Endpoint = $endpoint"
    [ -n "$keepalive" ] && echo "PersistentKeepalive = $keepalive"
    [ -n "$preshared" ] && echo "PresharedKey = $preshared"
    return 0
}

# Generate and write the configuration file
finalize_and_output() {
    priv_state="missing"
    [ -n "$cfg_priv" ] && priv_state="set"
    pub_state="missing"
    [ -n "$cfg_pub" ] && pub_state="set"
    log_debug "finalize_and_output - PrivateKey=$priv_state Address=${cfg_addr:-<none>} PublicKey=$pub_state Endpoint=${cfg_endpoint:-<none>} AllowedIPs=${cfg_allowed:-<none>} Output=${out_file:-wg-import.conf}"

    # Apply CLI overrides / additions
    [ -n "$opt_pub" ]     && cfg_pub="$opt_pub"
    [ -n "$opt_priv" ]    && cfg_priv="$opt_priv"
    [ -n "$opt_addr" ]    && cfg_addr="$opt_addr"
    [ -n "$opt_ifname" ]  && cfg_ifname="$opt_ifname"

    # Normalize AllowedIPs from CONFIG
    if [ -n "$cfg_allowed" ]; then
      cfg_allowed=$(printf "%s" "$cfg_allowed" | tr ',\n' '  ' | tr -s ' ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | tr ' ' ',')
      cfg_allowed=$(sanitize_allowed_ips "$cfg_allowed")
      log_debug "Normalized AllowedIPs from config: $cfg_allowed"
    fi
    # Normalize DNS if provided
    [ -n "$dns" ] && dns=$(printf "%s" "$dns" | tr ',\n' '  ' | tr -s ' ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | tr ' ' ',')

    # If user passed --allowed, treat it as ADDITIONAL networks and merge
    if [ -n "$opt_allowed" ]; then
      add_norm=$(printf "%s" "$opt_allowed" | tr ',\n' '  ' | tr -s ' ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | tr ' ' ',')
      add_norm=$(sanitize_allowed_ips "$add_norm")
      log_debug "Merging CLI --allowed networks: $add_norm"
      if [ -n "$cfg_allowed" ]; then
        cfg_allowed="$(merge_csv_unique "$cfg_allowed" "$add_norm")"
      else
        cfg_allowed="$add_norm"
      fi
      [ -n "$cfg_allowed" ] && cfg_allowed=$(sanitize_allowed_ips "$cfg_allowed")
      log_debug "AllowedIPs after CLI merge: ${cfg_allowed:-<none>}"
    fi

    # Endpoint resolution: prefer --endpoint; else CONFIG_endpoint
    endpoint="$cfg_endpoint"
    [ -n "$opt_endpoint" ] && endpoint="$opt_endpoint"

    # If port override is given, ensure endpoint has that port (replace or append)
    if [ -n "$opt_port" ]; then
      [ -z "$endpoint" ] && [ -n "$cfg_endpoint" ] && endpoint="$cfg_endpoint"
      [ -n "$endpoint" ] && endpoint="$(ensure_port "$endpoint" "$opt_port")"
    elif [ -n "$cfg_port" ]; then
      case "$endpoint" in
        *:*) : ;;
        *)   [ -n "$endpoint" ] && endpoint="${endpoint}:${cfg_port}" ;;
      esac
    fi

    # Validate required fields
    missing=""
    [ -z "${cfg_priv:-}" ]     && missing="${missing} PrivateKey"
    [ -z "${cfg_addr:-}" ]     && missing="${missing} Address"
    [ -z "${cfg_pub:-}" ]      && missing="${missing} PublicKey"
    [ -z "${endpoint:-}" ]     && missing="${missing} Endpoint"
    [ -z "${cfg_allowed:-}" ]  && missing="${missing} AllowedIPs"

    if [ -n "$missing" ]; then
      echo "ERROR: Missing required fields:${missing}" >&2
      echo "Hint: add via --private-key/--public-key/--address/--allowed/--endpoint [--port]" >&2
      exit 2
    fi

    config_content=$(generate_config_text)
    log_debug "Writing WireGuard config to ${out_file:-stdout}"

    if [ "$out_file" = "-" ]; then
      echo "$config_content"
    else
      dir=$(dirname -- "$out_file")
      [ -n "$dir" ] && [ "$dir" != "." ] && mkdir -p -- "$dir"
      umask 077
      echo "$config_content" > "$out_file"
      echo "Wrote WireGuard config to: $out_file"
    fi

    # Generate QR code if requested
    if [ -n "$qr_file" ] || [ "$qr_terminal" -eq 1 ]; then
      if [ -n "$qr_file" ]; then
        generate_qr_code "$config_content" "$qr_file"
      fi

      if [ "$qr_terminal" -eq 1 ]; then
        echo "QR Code for mobile import:"
        display_qr_terminal "$config_content"
      fi
    fi
}

# Process CONFIG_* input from STDIN
process_config_input() {
  while IFS= read -r line || [ -n "${line:-}" ]; do
    case "$line" in
      CONFIG_*)
         # Extract key and value
         key=$(echo "$line" | cut -d'=' -f1)
         value=$(echo "$line" | cut -d'=' -f2-)

         # Remove quotes and trim spaces
         value=$(echo "$value" | sed 's/^"\(.*\)"$/\1/' | sed "s/^'\(.*\)'$/\1/" | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//')
         # Remove any remaining quotes
         value=$(printf "%s" "$value" | tr -d '"')
         # Strip inline comments
         value=$(printf "%s" "$value" | sed 's/[[:space:]]#.*$//')
         value=$(echo "$value" | sed 's/[[:space:]]*$//')

         # Remove CONFIG_ prefix
         key=$(echo "$key" | sed 's/^CONFIG_//')

         # Convert to lowercase for matching
         lk=$(echo "$key" | tr '[:upper:]' '[:lower:]')

         # Set global config variables
         case "$lk" in
           privatekey) cfg_priv="$value" ;;
           pubkey|publickey) cfg_pub="$value" ;;
           address) cfg_addr="$value" ;;
           allowedips|allowedip) cfg_allowed="$value" ;;
           endpoint) cfg_endpoint="$value" ;;
           port) cfg_port="$value" ;;
           ifname) cfg_ifname="$value" ;;
           dns) dns="$value" ;;
           mtu) mtu="$value" ;;
           persistentkeepalive) keepalive="$value" ;;
         esac
        ;;
    esac
  done
}

# Interactive tunnel creation workflow
interactive_create_tunnel() {
   # Require jq for JSON parsing
   if ! command -v jq >/dev/null 2>&1; then
     echo "ERROR: jq is required for interactive tunnel creation. Please install jq." >&2
     return 1
   fi

   echo "Harmony SASE WireGuard Tunnel Creation"
   echo "========================================"
   echo

   # Verify API access first
   if ! verify_api_access; then
     echo "ERROR: API verification failed. Cannot proceed with tunnel creation." >&2
     echo "Please check your API key, region, and network connectivity." >&2
     return 1
   fi

   echo

   if ! networks_json=$(load_networks_json); then
     return 1
   fi

   if ! network_id=$(select_network_from_json "$networks_json"); then
     return 1
   fi

   if ! region_id=$(select_region_from_json "$networks_json" "$network_id"); then
     return 1
   fi

   gateway_dns=$(select_gateway_from_json "$networks_json" "$network_id" "$region_id") || return 1

   gateway_id=$(echo "$networks_json" | jq -r       --arg nid "$network_id"       --arg rid "$region_id"       --arg gdns "$gateway_dns" '
      (if type=="object" and .data then .data else . end)
      | .[]
      | select(.id == $nid)
      | .regions[]?
      | select(.id == $rid)
      | .instances[]?
      | select(.dns == $gdns)
      | .id // empty
    ')

   if [ -z "$gateway_id" ] || [ "$gateway_id" = "null" ]; then
     echo "ERROR: Could not find gateway ID for selected gateway"
     return 1
   fi

   # Get tunnel configuration from user
   echo
   echo "Tunnel Configuration:"
   echo "===================="

   # Ask for tunnel type
   echo "Select tunnel type:"
   echo "1) Client tunnel (for connecting a single device)"
   echo "2) Router tunnel (for connecting a network/router)"
   printf "Select option (1-2): "
   read -r tunnel_type_choice

   case "$tunnel_type_choice" in
     1)
       echo
       echo "Client tunnel selected."
       printf "Enter client IP address (e.g., 192.168.99.4): "
       read -r client_ip
       if [ -z "$client_ip" ]; then
         client_ip="192.168.99.4"
         echo "Using default: $client_ip"
       fi
       # Remove any user-provided mask and force /32 for client tunnels
       client_ip_no_mask=$(printf "%s" "$client_ip" | cut -d'/' -f1)
       if ! is_valid_ipv4 "$client_ip_no_mask"; then
         echo "ERROR: Client IP must be a valid IPv4 address" >&2
         return 1
       fi
       remote_subnets="[\"${client_ip_no_mask}/32\"]"
       ;;
     2)
       echo
       echo "Router tunnel selected."
       printf "Enter local networks (comma-separated, e.g., 192.168.1.0/24,10.0.0.0/8): "
       read -r local_networks
       if [ -z "$local_networks" ]; then
         echo "ERROR: Local networks are required for router tunnels"
         return 1
       fi
       # Convert comma-separated to JSON array
       if ! remote_subnets=$(echo "$local_networks" | tr ',' '\n' | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//' | jq -R . | jq -s . 2>/dev/null); then
         echo "ERROR: Failed to parse network list"
         return 1
       fi
       ;;
     *)
       echo "ERROR: Invalid tunnel type selection"
       return 1
       ;;
   esac

   echo
   printf "Enter remote endpoint public IP (default 0.0.0.0 to allow any source): "
   read -r remote_endpoint
   if [ -z "$remote_endpoint" ]; then
     remote_endpoint="0.0.0.0"
     echo "Using 0.0.0.0 (accept connections from any remote IP)"
   fi

   if ! is_valid_ipv4 "$remote_endpoint"; then
     echo "ERROR: Remote endpoint must be a valid IPv4 address" >&2
     return 1
   fi

   # Ask for tunnel name
   echo
   printf "Enter tunnel name (3-15 characters): "
   read -r tunnel_name
   if [ -z "$tunnel_name" ]; then
     tunnel_name="WireGuard-$(date +%s | tail -c 5)"
     echo "Using generated name: $tunnel_name"
   fi

   # Validate tunnel name length
   if [ ${#tunnel_name} -lt 3 ] || [ ${#tunnel_name} -gt 15 ]; then
     echo "ERROR: Tunnel name must be 3-15 characters long"
     return 1
   fi

   # Create tunnel
   echo
   echo "Creating WireGuard tunnel..."
   if ! tunnel_response=$(create_tunnel "$network_id" "$region_id" "$gateway_id" "$tunnel_name" "$remote_subnets" "$remote_endpoint"); then
     return 1
   fi

   # Extract status URL and monitor deployment
   status_url=$(echo "$tunnel_response" | sed 's/.*"statusUrl":"\([^"]*\)".*/\1/')
   if [ -z "$status_url" ]; then
     echo "ERROR: No status URL found in tunnel creation response" >&2
     return 1
   fi

   if ! operation_result=$(monitor_async_operation "$status_url"); then
     return 1
   fi

   # Extract tunnel ID from operation result
   tunnel_id=$(echo "$operation_result" | sed 's|.*/wireguard/\([^"]*\).*|\1|')
   if [ -z "$tunnel_id" ]; then
     echo "ERROR: Could not extract tunnel ID from operation result" >&2
     return 1
   fi

   echo "Tunnel created successfully with ID: $tunnel_id"

   # Re-fetch networks to get updated tunnel list including the new tunnel with requestConfigToken
   echo "Refreshing network information..."
   if ! updated_networks_json=$(api_call "GET" "/v2.1/networks" ""); then
     echo "ERROR: Failed to refresh network information" >&2
     return 1
   fi

  # Collect routes from other tunnels in the network
  log_debug "Collecting routes from other tunnels in network $network_id"
  structure_hint=$(echo "$updated_networks_json" | jq -r 'if type == "object" and .data then "Response wrapped in .data" else "Direct array response" end' 2>/dev/null || echo "")
  [ -n "$structure_hint" ] && log_debug "Network JSON layout: $structure_hint"
  network_presence=$(echo "$updated_networks_json" | jq -r --arg nid "$network_id" '
    (if type=="object" and .data then .data else . end)
    | [ .[] | select(.id == $nid) ]
    | if length > 0 then "found" else empty end
  ' 2>/dev/null || echo "")
  [ -n "$network_presence" ] && log_debug "Network lookup result: $network_presence"
  tunnel_count=$(echo "$updated_networks_json" | jq -r --arg nid "$network_id" '
    (if type=="object" and .data then .data else . end)
    | [ .[] | select(.id == $nid) | .regions[]? | .instances[]? | .tunnels[]? ]
    | length
  ' 2>/dev/null || echo "")
  [ -n "$tunnel_count" ] && log_debug "Total tunnels found in network: $tunnel_count"
  tunnel_analysis=$(echo "$updated_networks_json" | jq -r --arg nid "$network_id" --arg tid "$tunnel_id" '
    (if type=="object" and .data then .data else . end)
    | .[]
    | select(.id == $nid)
    | .regions[]?
    | .instances[]?
    | .tunnels[]?
    | select(.id != $tid)
    | "Tunnel \(.id) (\(.type)): leftAllowedIP=\(.leftAllowedIP // [] | join(",")) leftSubnets=\(.leftSubnets // [] | join(",")) rightSubnets=\(.rightSubnets // [] | join(","))"
  ' 2>/dev/null || echo "")
  [ -n "$tunnel_analysis" ] && log_debug_block "Detailed tunnel analysis" "$tunnel_analysis"

  other_routes=$(collect_network_routes "$updated_networks_json" "$tunnel_id")
  log_debug "Found routes from other tunnels: ${other_routes:-<none>}"

   # Convert to CSV format
   if [ -n "$other_routes" ]; then
     other_routes_csv=$(echo "$other_routes" | tr '\n' ',' | sed 's/,$//')
     other_routes_csv=$(sanitize_allowed_ips "$other_routes_csv")
   else
     other_routes_csv=""
   fi

   # Extract requestConfigToken from the updated networks response
  request_config_token=$(echo "$updated_networks_json" | jq -r \
    --arg nid "$network_id" \
    --arg tid "$tunnel_id" '
    (if type=="object" and .data then .data else . end)
    | .[]
     | select(.id == $nid)
     | .regions[]?
     | .instances[]?
     | .tunnels[]?
     | select(.id == $tid)
     | .requestConfigToken // empty
   ' 2>/dev/null || echo "")
  if [ -z "$request_config_token" ] || [ "$request_config_token" = "null" ] || [ "$request_config_token" = "empty" ]; then
    echo "ERROR: No valid requestConfigToken found for tunnel $tunnel_id" >&2
    log_debug_block "Updated networks response" "$updated_networks_json"
    return 1
  fi

  log_debug "Retrieved requestConfigToken for tunnel $tunnel_id: $request_config_token"

  # Fetch WireGuard config using the token
  if ! wireguard_script_file=$(fetch_wireguard_config "$network_id" "$tunnel_id" "$request_config_token"); then
    return 1
  fi

   # Process the WireGuard script to set config variables
  process_wireguard_script "$wireguard_script_file"

  priv_state="missing"
  [ -n "$cfg_priv" ] && priv_state="set"
  pub_state="missing"
  [ -n "$cfg_pub" ] && pub_state="set"
  log_debug "Config fields after script parsing - PrivateKey=$priv_state PublicKey=$pub_state Address=${cfg_addr:-<none>} Endpoint=${cfg_endpoint:-<none>} AllowedIPs=${cfg_allowed:-<none>}"

  # Set output file to tunnel name with hsase- prefix
  out_file="hsase-${tunnel_name}.conf"

   # Merge routes from other tunnels
  if [ -n "$other_routes_csv" ]; then
    cfg_allowed=$(merge_csv_unique "$cfg_allowed" "$other_routes_csv")
    cfg_allowed=$(sanitize_allowed_ips "$cfg_allowed")
    log_debug "AllowedIPs after merging routes from other tunnels: ${cfg_allowed:-<none>}"
  fi

  finalize_and_output
  return 0
}

interactive_delete_tunnel() {
   if ! command -v jq >/dev/null 2>&1; then
     echo "ERROR: jq is required for interactive tunnel deletion. Please install jq." >&2
     return 1
   fi

   echo "Harmony SASE WireGuard Tunnel Deletion"
   echo "========================================"
   echo

   if ! verify_api_access; then
     echo "ERROR: API verification failed. Cannot proceed with tunnel deletion." >&2
     return 1
   fi

   echo
   if ! networks_json=$(load_networks_json); then
     return 1
   fi

   if ! network_id=$(select_network_from_json "$networks_json"); then
     return 1
   fi

   echo
   echo "Fetching tunnels for selected network..."

   tunnel_entries=$(list_wireguard_tunnels "$networks_json" "$network_id")

   if [ -z "$tunnel_entries" ]; then
     echo "ERROR: No WireGuard tunnels found in selected network"
     return 1
   fi


   ids_file=$(mktemp -t hsase-delete-ids.XXXXXX) || {
     echo "ERROR: Failed to create temporary file" >&2
     return 1
   }
   register_temp_file "$ids_file"
   labels_file=$(mktemp -t hsase-delete-labels.XXXXXX) || {
     rm -f -- "$ids_file"
     echo "ERROR: Failed to create temporary file" >&2
     return 1
   }
   register_temp_file "$labels_file"

   echo
   echo "Available WireGuard tunnels:"

   old_IFS="$IFS"
   IFS='
'
   idx=1
   for entry in $tunnel_entries; do
     tunnel_id=$(printf "%s" "$entry" | cut -f1)
     tunnel_label=$(printf "%s" "$entry" | cut -f2-)
     printf "%d) %s (ID: %s)\n" "$idx" "$tunnel_label" "$tunnel_id"
     printf "%s\n" "$tunnel_id" >> "$ids_file"
     printf "%s\n" "$tunnel_label" >> "$labels_file"
     idx=$((idx + 1))
   done
   IFS="$old_IFS"

   total=$((idx - 1))
   if [ "$total" -le 0 ]; then
     echo "ERROR: No tunnels available for deletion"
     rm -f -- "$ids_file" "$labels_file"
     return 1
   fi

   echo
   printf "Enter tunnel numbers to delete (comma-separated): "
   read -r delete_choices
   delete_choices=$(printf "%s" "$delete_choices" | tr ',;' ' ')

   if [ -z "$delete_choices" ]; then
     echo "ERROR: No tunnels selected for deletion"
     rm -f -- "$ids_file" "$labels_file"
     return 1
   fi

   selected_ids=""
   selected_labels=""
   seen_indices=""
   for choice in $delete_choices; do
     case "$choice" in
       *[!0-9]*|"") echo "ERROR: Invalid selection: $choice" >&2; rm -f -- "$ids_file" "$labels_file"; return 1 ;;
     esac
     if [ "$choice" -lt 1 ] || [ "$choice" -gt "$total" ]; then
       echo "ERROR: Selection out of range: $choice" >&2
       rm -f -- "$ids_file" "$labels_file"
       return 1
     fi
     case " $seen_indices " in
       *" $choice "*) continue ;;
     esac
     seen_indices="${seen_indices} $choice"
     tunnel_id=$(sed -n "${choice}p" "$ids_file")
     tunnel_label=$(sed -n "${choice}p" "$labels_file")
     if [ -z "$tunnel_id" ]; then
       echo "ERROR: Failed to resolve tunnel for selection $choice" >&2
       rm -f -- "$ids_file" "$labels_file"
       return 1
     fi
     selected_ids="${selected_ids}${selected_ids:+
}$tunnel_id"
     selected_labels="${selected_labels}${selected_labels:+
}$tunnel_label"
   done

   echo
   echo "The following tunnels will be deleted:"
   old_IFS="$IFS"
   IFS='
'
   for label in $selected_labels; do
     echo " - $label"
   done
   IFS="$old_IFS"
   echo
   printf "Type DELETE to confirm: "
   read -r confirmation
   case "$confirmation" in
     DELETE|delete|Delete) ;;
     *)
       echo "Deletion cancelled."
       rm -f -- "$ids_file" "$labels_file"
       return 0
       ;;
   esac

   echo
   status=0
   old_IFS="$IFS"
   IFS='
'
   for tunnel_id in $selected_ids; do
     echo "Deleting tunnel ID: $tunnel_id ..."
     if delete_wireguard_tunnel "$network_id" "$tunnel_id"; then
       echo "✓ Deleted $tunnel_id"
     else
       echo "ERROR: Failed to delete tunnel $tunnel_id" >&2
       status=1
     fi
     echo
   done
   IFS="$old_IFS"

   rm -f -- "$ids_file" "$labels_file"
   return $status
}

interactive_get_tunnel_config() {
   if ! command -v jq >/dev/null 2>&1; then
     echo "ERROR: jq is required for interactive config retrieval. Please install jq." >&2
     return 1
   fi

   echo "Harmony SASE WireGuard Config Retrieval"
   echo "========================================"
   echo

   if ! verify_api_access; then
     echo "ERROR: API verification failed. Cannot proceed with config retrieval." >&2
     return 1
   fi

   echo
   if ! networks_json=$(load_networks_json); then
     return 1
   fi

   if ! network_id=$(select_network_from_json "$networks_json"); then
     return 1
   fi

   echo
   echo "Fetching WireGuard tunnels..."

   tunnel_entries=$(list_wireguard_tunnels "$networks_json" "$network_id")

   if [ -z "$tunnel_entries" ]; then
     echo "ERROR: No WireGuard tunnels found in selected network"
     return 1
   fi

   old_IFS="$IFS"
   IFS='
'
   set --
   for entry in $tunnel_entries; do
     tunnel_id=$(printf "%s" "$entry" | cut -f1)
     tunnel_label=$(printf "%s" "$entry" | cut -f2-)
     set -- "$@" "$tunnel_id | $tunnel_label"
   done
   IFS="$old_IFS"

   if ! selected_line=$(select_from_list "Select tunnel to export:" "$@") || [ -z "$selected_line" ]; then
     return 1
   fi

   tunnel_id=$(printf "%s" "$selected_line" | cut -d'|' -f1 | tr -d ' ')
   tunnel_label=$(printf "%s" "$selected_line" | cut -d'|' -f2- | sed 's/^ //')

   selected_entry=$(printf "%s\n" "$tunnel_entries" | while IFS= read -r entry; do
     if [ "$(printf "%s" "$entry" | cut -f1)" = "$tunnel_id" ]; then
       printf "%s\n" "$entry"
       break
     fi
   done)
   if [ -z "$selected_entry" ]; then
     echo "ERROR: Failed to resolve tunnel entry" >&2
     return 1
   fi

   tunnel_id=$(printf "%s" "$selected_entry" | cut -f1)
   tunnel_label=$(printf "%s" "$selected_entry" | cut -f2-)

   if [ -z "$tunnel_id" ]; then
     echo "ERROR: Missing tunnel ID for selection" >&2
     return 1
   fi

   base_name=$(echo "$tunnel_label" | sed 's/ (Region:.*$//' | sed 's/[[:space:]]*$//')
   [ -z "$base_name" ] && base_name="$tunnel_id"
   base_name=$(sanitize_filename "$base_name")
   [ -z "$base_name" ] && base_name="$tunnel_id"

   request_config_token=$(echo "$networks_json" | jq -r \
     --arg nid "$network_id" \
     --arg tid "$tunnel_id" '
     (if type=="object" and .data then .data else . end)
     | .[]
     | select(.id == $nid)
     | .regions[]?
     | .instances[]?
     | .tunnels[]?
     | select(.id == $tid)
     | .requestConfigToken // empty
   ' 2>/dev/null || echo "")

  if [ -z "$request_config_token" ] || [ "$request_config_token" = "null" ]; then
    log_debug "Refreshing networks to obtain config token"
    if ! networks_json=$(api_call "GET" "/v2.1/networks" ""); then
      echo "ERROR: Failed to refresh network data for config token" >&2
      return 1
    fi
     request_config_token=$(echo "$networks_json" | jq -r \
       --arg nid "$network_id" \
       --arg tid "$tunnel_id" '
       (if type=="object" and .data then .data else . end)
       | .[]
       | select(.id == $nid)
       | .regions[]?
       | .instances[]?
       | .tunnels[]?
       | select(.id == $tid)
       | .requestConfigToken // empty
     ' 2>/dev/null || echo "")
   fi

   if [ -z "$request_config_token" ] || [ "$request_config_token" = "null" ]; then
     echo "ERROR: No requestConfigToken available for tunnel $tunnel_id" >&2
     return 1
   fi

   if ! script_file=$(fetch_wireguard_config "$network_id" "$tunnel_id" "$request_config_token"); then
     return 1
   fi

   process_wireguard_script "$script_file"

   other_routes=$(collect_network_routes "$networks_json" "$tunnel_id")
   if [ -n "$other_routes" ]; then
     other_routes_csv=$(echo "$other_routes" | tr '\n' ',' | sed 's/,$//')
     other_routes_csv=$(sanitize_allowed_ips "$other_routes_csv")
     if [ -n "$other_routes_csv" ]; then
       cfg_allowed=$(merge_csv_unique "$cfg_allowed" "$other_routes_csv")
       cfg_allowed=$(sanitize_allowed_ips "$cfg_allowed")
     fi
   fi

   out_file="hsase-${base_name}.conf"
   finalize_and_output
   return 0
}

# Helper function to merge CSV lists uniquely
merge_csv_unique() {
  base_csv="$1"
  add_csv="$2"

  # If both are empty, return empty
  if [ -z "$base_csv" ] && [ -z "$add_csv" ]; then
    return
  fi

  # If base is empty, return add
  if [ -z "$base_csv" ]; then
    echo "$add_csv"
    return
  fi

  # If add is empty, return base
  if [ -z "$add_csv" ]; then
    echo "$base_csv"
    return
  fi

  # Split both CSVs into lines, combine, remove duplicates, join back
  {
    printf "%s\n" "$base_csv" | tr ',' '\n'
    printf "%s\n" "$add_csv" | tr ',' '\n'
  } | sed '/^[[:space:]]*$/d' | sort | uniq | tr '\n' ',' | sed 's/,$//'
}

# Create a new WireGuard tunnel via API
create_tunnel() {
  network_id="$1"
  region_id="$2"
  gateway_id="$3"
  tunnel_name="$4"
  remote_subnets="$5"
  remote_endpoint="$6"

  # Build the JSON payload
  payload=$(cat <<EOF
{
  "tunnelName": "$tunnel_name",
  "type": "connector",
  "networkId": "$network_id",
  "regionID": "$region_id",
  "gatewayID": "$gateway_id",
  "remoteEndpoint": "$remote_endpoint",
  "remoteSubnets": $remote_subnets
}
EOF
)

  log_debug_block "Creating tunnel payload" "$payload"

  # Create the tunnel
  if ! response=$(api_call "POST" "/v2.1/networks/${network_id}/tunnels/wireguard" "$payload"); then
    echo "ERROR: Failed to create tunnel" >&2
    return 1
  fi

  echo "$response"
}

delete_wireguard_tunnel() {
  network_id="$1"
  tunnel_id="$2"

  log_debug "Deleting tunnel $tunnel_id from network $network_id"

  if ! response=$(api_call "DELETE" "/v2.1/networks/${network_id}/tunnels/wireguard/${tunnel_id}" "{}"); then
    echo "ERROR: API request to delete tunnel $tunnel_id failed" >&2
    return 1
  fi

  status_url=$(echo "$response" | sed -n 's/.*"statusUrl":"\([^"]*\)".*/\1/p')
  if [ -n "$status_url" ]; then
    log_debug "Monitoring deletion status via $status_url"
    if ! monitor_async_operation "$status_url"; then
      return 1
    fi
  fi

  return 0
}

# Monitor async operation status
monitor_async_operation() {
  status_url="$1"
  max_attempts=60  # 10 minutes with 10s intervals
  attempt=1

  echo "Monitoring tunnel operation status..." >&2

  while [ $attempt -le $max_attempts ]; do
    # Extract status ID from URL
    status_id=$(echo "$status_url" | sed 's|.*/status/||')

    if ! response=$(api_call "GET" "/v2.1/networks/status/${status_id}" ""); then
      echo "Warning: Failed to check status (attempt $attempt)" >&2
    else
      # Check if completed
      completed=$(echo "$response" | jq -r '.completed // false' 2>/dev/null || echo "false")
      if [ "$completed" = "true" ]; then
        echo "Tunnel creation completed!" >&2
        echo "$response"
        return 0
      fi

      # Check for errors
      error=$(echo "$response" | jq -r '.error // empty' 2>/dev/null || echo "")
      if [ -n "$error" ]; then
        echo "ERROR: Tunnel creation failed: $error" >&2
        return 1
      fi
    fi

    echo "Operation still in progress... (attempt $attempt/$max_attempts)" >&2
    sleep 10
    attempt=$((attempt + 1))
  done

  echo "ERROR: Tunnel creation timed out" >&2
  return 1
}

# Collect routes from other tunnels in the network
collect_network_routes() {
  networks_json="$1"
  exclude_tunnel_id="$2"

  routes=$(echo "$networks_json" | jq -r \
    --arg exclude "$exclude_tunnel_id" '
    (if type=="object" and .data then .data else . end)
    | .[]
    | .regions[]?
    | .instances[]?
    | .tunnels[]?
    | select(.id != $exclude)
    | (.leftAllowedIP // []) + (.leftSubnets // []) + (.rightSubnets // [])
    | .[]
  ' 2>/dev/null | sort | uniq)

  echo "$routes"
}

# Fetch WireGuard configuration using requestConfigToken
fetch_wireguard_config() {
  network_id="$1"
  tunnel_id="$2"
  request_config_token="$3"

  # Build the download URL (does not use /api/rest)
  case "$api_region" in
    us) config_base="https://api.perimeter81.com/api" ;;
    eu) config_base="https://api.eu.sase.checkpoint.com/api" ;;
    *)  config_base="https://api.${api_region}.sase.checkpoint.com/api" ;;
  esac

  config_url="${config_base}/networks/${network_id}/tunnels/${tunnel_id}/wireguard-config/${request_config_token}"

  log_debug "Fetching config from: $config_url"

  response=$(curl -s -w "HTTPSTATUS:%{http_code}" "$config_url")
  http_status=$(echo "$response" | tr -d '\n' | sed -e 's/.*HTTPSTATUS://')
  response_body=$(echo "$response" | sed -e 's/HTTPSTATUS:.*//g')

  if [ "$http_status" != "200" ]; then
    echo "ERROR: Failed to fetch WireGuard configuration (HTTP $http_status)" >&2
    echo "Endpoint: $config_url" >&2
    echo "Response: $response_body" >&2
    return 1
  fi

  tmp_file=$(mktemp -t hsase-wg-config.XXXXXX) || {
    echo "ERROR: Failed to create temporary file for WireGuard config" >&2
    return 1
  }
  register_temp_file "$tmp_file"
  printf "%s" "$response_body" > "$tmp_file"
  echo "$tmp_file"
}

# Process WireGuard script response from API
process_wireguard_script() {
  script_file="$1"

  if [ ! -f "$script_file" ]; then
    echo "ERROR: Script file not found: $script_file" >&2
    return 1
  fi

  extracted_script=""
  if command -v jq >/dev/null 2>&1; then
    extracted_script=$(jq -r '.script // empty' "$script_file" 2>/dev/null || printf "")
  fi

  if [ -n "$extracted_script" ] && [ "$extracted_script" != "null" ] && [ "$extracted_script" != "empty" ]; then
    printf "%s" "$extracted_script" > "$script_file"
  fi

  if [ ! -s "$script_file" ]; then
    echo "ERROR: No script found in API response" >&2
    rm -f -- "$script_file"
    return 1
  fi

  script_size=$(wc -c < "$script_file" 2>/dev/null || echo "?")
  log_debug "Processing script content received from API (size: ${script_size} bytes)"

  process_config_input < "$script_file"
  rm -f -- "$script_file"
}

# Load configuration from file
load_config() {
  config_file="$1"

  if [ ! -f "$config_file" ]; then
    return 0  # Config file not required, skip silently
  fi

  if [ ! -r "$config_file" ]; then
    echo "Warning: Cannot read config file: $config_file" >&2
    return 0
  fi

  # Read config file line by line; temporarily disable -e so read EOF doesn't exit
  set +e
  while IFS='=' read -r key value; do
    # Skip comments and empty lines
    case "$key" in
      \#*|'') continue ;;
    esac

    # Remove quotes from value
    value=$(echo "$value" | sed 's/^"\(.*\)"$/\1/' | sed "s/^'\(.*\)'$/\1/")

    case "$key" in
      API_KEY) [ -z "$api_key" ] && api_key="$value" ;;
      API_REGION) [ -z "$api_region" ] && api_region="$value" ;;
      DEBUG|DEBUG_API) [ "$value" = "1" ] && debug_api=1 ;;
    esac
  done < "$config_file"
  set -e
}

usage() {
  cat <<EOF
Harmony SASE WireGuard Config Converter

Basic mode (stdin/config URL; no API key needed):
  curl -s [Harmony SASE WireGuard URL] | $0 [options]
  cat CONFIG_snippet.sh | $0 [options]

API workflows (require --api-key or harmony-sase.conf):
  $0 --create-tunnel [options]
  $0 --delete-tunnel [options]
  $0 --get-tunnel-config [options]

Only one of --create-tunnel, --delete-tunnel, or --get-tunnel-config may be supplied.

Options:
  -o, --output FILE        Output file (use "-" for stdout) [default: wg-import.conf]
      --private-key KEY    Override PrivateKey
      --public-key KEY     Override Peer PublicKey
      --address CIDR       Override Interface Address (e.g., 10.0.0.2/32)
      --allowed CIDRS      Add additional AllowedIPs (space/comma separated). May be repeated.
                           Converter never auto-adds 0.0.0.0/0—declare desired routes explicitly.
      --endpoint HOST[:P]  Override Endpoint host[:port]
      --port P             Override Endpoint port (if not present in --endpoint/CONFIG_endpoint)
      --dns LIST           Optional DNS list (comma or space separated)
      --mtu N              Optional MTU for [Interface]
      --keepalive S        PersistentKeepalive seconds [default: 25]
      --preshared-key KEY  Optional PresharedKey for [Peer]
      --ifname NAME        Optional interface name hint (not required by client)
      --qr-code FILE       Generate QR code image file for mobile import
      --qr-terminal        Display QR code in terminal (ASCII art)
      --qr-size N          QR code pixel size [default: 256]
      --api-key KEY        Harmony SASE API key (deprecated alias: --api-token KEY)
      --api-region REGION  Harmony SASE API region (eu, us, etc.) [default: eu]
      --debug              Enable verbose debugging output
      --create-tunnel      Interactive API mode: create a new tunnel
      --delete-tunnel      Interactive API mode: delete existing tunnels
      --get-tunnel-config  Interactive API mode: export an existing tunnel config
  -h, --help               Show this help
EOF
}

# Parse command line arguments
while [ $# -gt 0 ]; do
  case "$1" in
    -o|--output)        out_file="${2:?}"; shift 2 ;;
    --private-key)      opt_priv="${2:?}"; shift 2 ;;
    --public-key)       opt_pub="${2:?}"; shift 2 ;;
    --address)          opt_addr="${2:?}"; shift 2 ;;
    --allowed)
      # accumulate; supports multiple --allowed flags
      opt_allowed="${opt_allowed}${opt_allowed:+ }${2:?}"
      shift 2
      ;;
    --endpoint)         opt_endpoint="${2:?}"; shift 2 ;;
    --port)             opt_port="${2:?}"; shift 2 ;;
    --dns)              dns="${2:?}"; shift 2 ;;
    --mtu)              mtu="${2:?}"; shift 2 ;;
    --keepalive)        keepalive="${2:?}"; shift 2 ;;
    --preshared-key)    preshared="${2:?}"; shift 2 ;;
    --ifname)           opt_ifname="${2:?}"; shift 2 ;;
     --qr-code)          qr_file="${2:?}"; shift 2 ;;
     --qr-terminal)      qr_terminal=1; shift ;;
     --qr-size)          qr_size="${2:?}"; shift 2 ;;
     --api-key)          api_key="${2:?}"; shift 2 ;;
     --api-token)        api_key="${2:?}"; shift 2 ;;  # deprecated alias
     --api-region)       api_region="${2:?}"; shift 2 ;;
     --debug)            debug_api=1; shift ;;
     --debug-api)        debug_api=1; shift ;;  # deprecated alias
     --create-tunnel)    create_tunnel=1; shift ;;
     --delete-tunnel)    delete_tunnel=1; shift ;;
     --get-tunnel-config) get_tunnel_config=1; shift ;;
     -h|--help)          usage; exit 0 ;;
    *)                  echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# Ensure mutually exclusive interactive modes
mode_count=$((create_tunnel + delete_tunnel + get_tunnel_config))
if [ "$mode_count" -gt 1 ]; then
  echo "ERROR: --create-tunnel, --delete-tunnel, and --get-tunnel-config are mutually exclusive" >&2
  exit 2
fi

# Load configuration from file (command-line args take precedence)
load_config "$config_file"

# Main config processing
if [ "$create_tunnel" -eq 1 ]; then
  interactive_create_tunnel
elif [ "$delete_tunnel" -eq 1 ]; then
  interactive_delete_tunnel
elif [ "$get_tunnel_config" -eq 1 ]; then
  interactive_get_tunnel_config
else
  process_config_input
  finalize_and_output
fi
