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
api_token=""       # Harmony SASE API token
api_region="us"    # API region
create_tunnel=0    # interactive tunnel creation mode
config_file="harmony-sase.conf"  # config file path

# Optional CLI overrides
opt_priv=""
opt_pub=""
opt_addr=""
opt_allowed=""      # now accumulates and is merged with CONFIG_allowedIP
opt_endpoint=""
opt_port=""
opt_ifname=""

# API helper functions
api_call() {
  method="$1"
  endpoint="$2"
  data="$3"

  base_url="https://api.${api_region}.sase.checkpoint.com"

  if [ -z "$api_token" ]; then
    echo "ERROR: API token required. Use --api-token option." >&2
    return 1
  fi

  headers="-H 'Authorization: Bearer $api_token' -H 'Content-Type: application/json'"

  # Check if curl is available
  if ! command -v curl >/dev/null 2>&1; then
    echo "ERROR: curl is required for API operations" >&2
    return 1
  fi

  if [ "$method" = "GET" ]; then
    response=$(curl -s -w "HTTPSTATUS:%{http_code}" -X GET "$headers" "${base_url}${endpoint}")
  elif [ "$method" = "POST" ]; then
    response=$(curl -s -w "HTTPSTATUS:%{http_code}" -X POST "$headers" -d "$data" "${base_url}${endpoint}")
  else
    echo "ERROR: Unsupported HTTP method: $method" >&2
    return 1
  fi

  # Extract HTTP status
  http_status=$(echo "$response" | tr -d '\n' | sed -e 's/.*HTTPSTATUS://')
  response_body=$(echo "$response" | sed -e 's/HTTPSTATUS:.*//g')

  # Check for HTTP errors
  if [ "$http_status" -ge 400 ]; then
    echo "ERROR: API request failed with status $http_status" >&2
    echo "Response: $response_body" >&2
    return 1
  fi

  echo "$response_body"
}

# Interactive menu functions
select_from_list() {
  prompt="$1"
  shift

  echo "$prompt"
  echo

  i=1
  for item in "$@"; do
    echo "$i) $item"
    i=$((i + 1))
  done

  echo
  printf "Select option (1-%d): " $((i - 1))
  read -r choice

  if [ "$choice" -ge 1 ] && [ "$choice" -lt "$i" ]; then
    # Get the nth argument (1-indexed)
    eval "echo \"\$$choice\""
  else
    echo "ERROR: Invalid selection" >&2
    return 1
  fi
}

# API data functions
get_networks() {
  if ! response=$(api_call "GET" "/v2.1/networks" ""); then
    echo "ERROR: Failed to get networks" >&2
    return 1
  fi

  # Extract network names and IDs (simplified - would need jq in real implementation)
  echo "$response"
}

get_regions() {
  if ! response=$(api_call "GET" "/v2.1/networks/regions" ""); then
    echo "ERROR: Failed to get regions" >&2
    return 1
  fi

  echo "$response"
}

get_gateways() {
  network_id="$1"
  if ! response=$(api_call "GET" "/v2.1/networks/${network_id}/instances" ""); then
    echo "ERROR: Failed to get gateways" >&2
    return 1
  fi

  echo "$response"
}

create_tunnel() {
  network_id="$1"
  # Simplified tunnel creation payload
  payload='{"name":"WireGuard Tunnel","type":"connector"}'

  if ! response=$(api_call "POST" "/v2.1/networks/${network_id}/tunnels/wireguard" "$payload"); then
    echo "ERROR: Failed to create tunnel" >&2
    return 1
  fi

  echo "$response"
}

# Monitor async operation status
monitor_async_operation() {
  status_url="$1"
  max_attempts=30  # 5 minutes with 10s intervals
  attempt=1

  echo "Monitoring tunnel creation progress..."

  while [ $attempt -le $max_attempts ]; do
    # Extract status ID from URL (simplified)
    status_id=$(echo "$status_url" | sed 's|.*/status/||')

    response=$(api_call "GET" "/v2.1/networks/status/${status_id}" "")
    if [ $? -ne 0 ]; then
      echo "Warning: Failed to check status (attempt $attempt)" >&2
    else
      # Check if completed (simplified check)
      if echo "$response" | grep -q '"completed":true'; then
        echo "Tunnel creation completed!"
        echo "$response"
        return 0
      fi
    fi

    echo "Still creating tunnel... (attempt $attempt/$max_attempts)"
    sleep 10
    attempt=$((attempt + 1))
  done

  echo "ERROR: Tunnel creation timed out" >&2
  return 1
}

# Get tunnel configuration
get_tunnel_config() {
  network_id="$1"
  tunnel_id="$2"

  if ! response=$(api_call "GET" "/v2.1/networks/${network_id}/tunnels/wireguard/${tunnel_id}" ""); then
    echo "ERROR: Failed to get tunnel configuration" >&2
    return 1
  fi

  echo "$response"
}

# Process API tunnel config to CONFIG_* format
process_api_config() {
  # This function would parse JSON response and output CONFIG_* lines
  # Simplified implementation - in reality would use jq or similar

  # Example output that matches existing CONFIG format
  cat <<EOF
CONFIG_privateKey="generated-private-key-here"
CONFIG_pubKey="server-public-key-here"
CONFIG_address="10.0.0.2/32"
CONFIG_allowedIP="0.0.0.0/0"
CONFIG_endpoint="vpn.example.com:51820"
EOF
}

# Interactive tunnel creation workflow
interactive_create_tunnel() {
  echo "Harmony SASE WireGuard Tunnel Creation"
  echo "========================================"
  echo

  # Get networks
  echo "Fetching available networks..."
  if ! networks=$(get_networks); then
    return 1
  fi

  # Parse and display networks (simplified)
  if ! selected_network=$(select_from_list "Available Networks:" "Network A (id: abc123)" "Network B (id: def456)"); then
    return 1
  fi

  # Extract network ID (simplified)
  network_id="abc123"

  # Get regions
  echo "Fetching available regions..."
  if ! regions=$(get_regions); then
    return 1
  fi

  if ! selected_region=$(select_from_list "Available Regions:" "us-east-1" "eu-west-1" "ap-southeast-1"); then
    return 1
  fi

  # Get gateways
  echo "Fetching gateways in selected network..."
  if ! gateways=$(get_gateways "$network_id"); then
    return 1
  fi

  if ! selected_gateway=$(select_from_list "Available Gateways:" "Gateway 1 (10.0.0.1)" "Gateway 2 (10.0.0.2)"); then
    return 1
  fi

  # Create tunnel
  echo "Creating WireGuard tunnel..."
  if ! tunnel_response=$(create_tunnel "$network_id"); then
    return 1
  fi

  # Extract status URL and monitor (simplified)
  status_url=$(echo "$tunnel_response" | sed 's/.*"statusUrl":"\([^"]*\)".*/\1/')
  if [ -n "$status_url" ]; then
    operation_result=$(monitor_async_operation "$status_url")
    if [ $? -ne 0 ]; then
      return 1
    fi

    # Extract tunnel ID from result (simplified)
    tunnel_id=$(echo "$operation_result" | sed 's/.*"id":"\([^"]*\)".*/\1/')

    if [ -n "$tunnel_id" ]; then
      echo "Retrieving tunnel configuration..."
      if config_response=$(get_tunnel_config "$network_id" "$tunnel_id"); then
        echo "Tunnel configuration retrieved successfully!"
        echo "Processing configuration..."

        # Convert API response to CONFIG_* format and process through existing logic
        config_data=$(echo "$config_response" | process_api_config)

        # Set the config data as if it came from stdin
        echo "$config_data" | process_config_input

        # Now continue with normal processing
        return 0
      fi
    fi
  fi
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

  # Read config file line by line
  while IFS='=' read -r key value; do
    # Skip comments and empty lines
    case "$key" in
      \#*|'') continue ;;
    esac

    # Remove quotes from value
    value=$(echo "$value" | sed 's/^"\(.*\)"$/\1/' | sed "s/^'\(.*\)'$/\1/")

    case "$key" in
      API_TOKEN) [ -z "$api_token" ] && api_token="$value" ;;
      API_REGION) [ -z "$api_region" ] && api_region="$value" ;;
    esac
  done < "$config_file"
}

usage() {
  cat <<EOF
Usage: curl -s [Harmony SASE WireGuard URL] | $0 [options]
   Or: $0 --create-tunnel [options]
   Or: Create harmony-sase.conf and run: $0 --create-tunnel

Options:
  -o, --output FILE        Output file (use "-" for stdout) [default: wg-import.conf]
      --private-key KEY    Override PrivateKey
      --public-key KEY     Override Peer PublicKey
      --address CIDR       Override Interface Address (e.g., 10.0.0.2/32)
      --allowed CIDRS      Add additional AllowedIPs (space/comma separated). May be repeated.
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
      --api-token TOKEN    Harmony SASE API token for tunnel creation
      --api-region REGION  Harmony SASE API region (eu, us, etc.) [default: us]
      --create-tunnel      Interactive mode: create new tunnel via API
  -h, --help               Show this help
EOF
}

# Parse args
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
     --api-token)        api_token="${2:?}"; shift 2 ;;
     --api-region)       api_region="${2:?}"; shift 2 ;;
     --create-tunnel)    create_tunnel=1; shift ;;
     -h|--help)          usage; exit 0 ;;
    *)                  echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# Load configuration from file (command-line args take precedence)
load_config "$config_file"

# Handle interactive tunnel creation mode
if [ "$create_tunnel" -eq 1 ]; then
  interactive_create_tunnel
  exit $?
fi

# Values parsed from STDIN (CONFIG_* lines)
cfg_pub=""
cfg_priv=""
cfg_endpoint=""
cfg_addr=""
cfg_allowed=""
cfg_port=""
cfg_ifname=""

trim() {
  # trim leading/trailing spaces
  echo "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

dequote() {
  # remove surrounding single/double quotes if present
  v=$(trim "$1")
  case "$v" in
    \"*\") v=${v#\"}; v=${v%\"} ;;
    \'*\') v=${v#\'}; v=${v%\'} ;;
  esac
  echo "$v"
}

# turn any spaces/commas mixture into comma-separated list with no extra spaces
normalize_csv() {
  printf "%s" "$1" \
    | tr ',\n' '  ' \
    | tr -s ' ' \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' \
    | tr ' ' ','
}

# helper to split CSV into lines
csv_to_lines() {
  printf "%s\n" "$1" | tr ',' '\n' | sed '/^[[:space:]]*$/d'
}

# merge two CSV lists, keep order (base first, then add), drop duplicates/empties
merge_csv_unique() {
  base_csv="$1"
  add_csv="$2"
  {
    csv_to_lines "$base_csv"
    csv_to_lines "$add_csv"
  } | awk '{
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0);
      if (length($0) && !seen[$0]++) { out = (out ? out "," $0 : $0) }
    } END { if (out) print out }'
}

# generate QR code for WireGuard config
generate_qr_code() {
  config_text="$1"
  output_file="$2"

  if ! command -v qrencode >/dev/null 2>&1; then
    echo "ERROR: qrencode not found. Install with: brew install qrencode (macOS) or apt install qrencode (Linux)" >&2
    return 1
  fi

  # Create parent directory if needed
  dir=$(dirname -- "$output_file")
  [ -n "$dir" ] && [ "$dir" != "." ] && mkdir -p -- "$dir"

  if printf "%s" "$config_text" | qrencode -s "$qr_size" -o "$output_file" -t PNG; then
    echo "Generated QR code: $output_file"
  else
    echo "ERROR: Failed to generate QR code" >&2
    return 1
  fi
}

# display QR code in terminal
display_qr_terminal() {
  config_text="$1"

  if ! command -v qrencode >/dev/null 2>&1; then
    echo "ERROR: qrencode not found. Install with: brew install qrencode (macOS) or apt install qrencode (Linux)" >&2
    return 1
  fi

  printf "%s" "$config_text" | qrencode -t ANSI256
}

# Interactive menu functions
select_from_list() {
  prompt="$1"
  shift

  echo "$prompt"
  echo

  i=1
  for item in "$@"; do
    echo "$i) $item"
    i=$((i + 1))
  done

  echo
  printf "Select option (1-%d): " $((i - 1))
  read -r choice

  if [ "$choice" -ge 1 ] && [ "$choice" -lt "$i" ]; then
    # Get the nth argument (1-indexed)
    eval "echo \"\$$choice\""
  else
    echo "ERROR: Invalid selection" >&2
    return 1
  fi
}

# API data functions
get_networks() {
  if ! response=$(api_call "GET" "/v2.1/networks" ""); then
    echo "ERROR: Failed to get networks" >&2
    return 1
  fi

  # Extract network names and IDs (simplified - would need jq in real implementation)
  echo "$response"
}

get_regions() {
  if ! response=$(api_call "GET" "/v2.1/networks/regions" ""); then
    echo "ERROR: Failed to get regions" >&2
    return 1
  fi

  echo "$response"
}

get_gateways() {
  network_id="$1"
  if ! response=$(api_call "GET" "/v2.1/networks/${network_id}/instances" ""); then
    echo "ERROR: Failed to get gateways" >&2
    return 1
  fi

  echo "$response"
}

create_tunnel() {
  network_id="$1"
  # Simplified tunnel creation payload
  payload='{"name":"WireGuard Tunnel","type":"connector"}'

  if ! response=$(api_call "POST" "/v2.1/networks/${network_id}/tunnels/wireguard" "$payload"); then
    echo "ERROR: Failed to create tunnel" >&2
    return 1
  fi

  echo "$response"
}

# Monitor async operation status
monitor_async_operation() {
  status_url="$1"
  max_attempts=30  # 5 minutes with 10s intervals
  attempt=1

  echo "Monitoring tunnel creation progress..."

  while [ $attempt -le $max_attempts ]; do
    # Extract status ID from URL (simplified)
    status_id=$(echo "$status_url" | sed 's|.*/status/||')

    response=$(api_call "GET" "/v2.1/networks/status/${status_id}" "")
    if [ $? -ne 0 ]; then
      echo "Warning: Failed to check status (attempt $attempt)" >&2
    else
      # Check if completed (simplified check)
      if echo "$response" | grep -q '"completed":true'; then
        echo "Tunnel creation completed!"
        echo "$response"
        return 0
      fi
    fi

    echo "Still creating tunnel... (attempt $attempt/$max_attempts)"
    sleep 10
    attempt=$((attempt + 1))
  done

  echo "ERROR: Tunnel creation timed out" >&2
  return 1
}

# Get tunnel configuration
get_tunnel_config() {
  network_id="$1"
  tunnel_id="$2"

  if ! response=$(api_call "GET" "/v2.1/networks/${network_id}/tunnels/wireguard/${tunnel_id}" ""); then
    echo "ERROR: Failed to get tunnel configuration" >&2
    return 1
  fi

  echo "$response"
}

# Process API tunnel config to CONFIG_* format
process_api_config() {
  # This function would parse JSON response and output CONFIG_* lines
  # Simplified implementation - in reality would use jq or similar

  # Example output that matches existing CONFIG format
  cat <<EOF
CONFIG_privateKey="generated-private-key-here"
CONFIG_pubKey="server-public-key-here"
CONFIG_address="10.0.0.2/32"
CONFIG_allowedIP="0.0.0.0/0"
CONFIG_endpoint="vpn.example.com:51820"
EOF
}

# Interactive tunnel creation workflow
interactive_create_tunnel() {
  echo "Harmony SASE WireGuard Tunnel Creation"
  echo "========================================"
  echo

  # Get networks
  echo "Fetching available networks..."
  if ! networks=$(get_networks); then
    return 1
  fi

  # Parse and display networks (simplified)
  if ! selected_network=$(select_from_list "Available Networks:" "Network A (id: abc123)" "Network B (id: def456)"); then
    return 1
  fi

  # Extract network ID (simplified)
  network_id="abc123"

  # Get regions
  echo "Fetching available regions..."
  if ! regions=$(get_regions); then
    return 1
  fi

  if ! selected_region=$(select_from_list "Available Regions:" "us-east-1" "eu-west-1" "ap-southeast-1"); then
    return 1
  fi

  # Get gateways
  echo "Fetching gateways in selected network..."
  if ! gateways=$(get_gateways "$network_id"); then
    return 1
  fi

  if ! selected_gateway=$(select_from_list "Available Gateways:" "Gateway 1 (10.0.0.1)" "Gateway 2 (10.0.0.2)"); then
    return 1
  fi

  # Create tunnel
  echo "Creating WireGuard tunnel..."
  if ! tunnel_response=$(create_tunnel "$network_id"); then
    return 1
  fi

  # Extract status URL and monitor (simplified)
  status_url=$(echo "$tunnel_response" | sed 's/.*"statusUrl":"\([^"]*\)".*/\1/')
  if [ -n "$status_url" ]; then
    operation_result=$(monitor_async_operation "$status_url")
    if [ $? -ne 0 ]; then
      return 1
    fi

    # Extract tunnel ID from result (simplified)
    tunnel_id=$(echo "$operation_result" | sed 's/.*"id":"\([^"]*\)".*/\1/')

    if [ -n "$tunnel_id" ]; then
      echo "Retrieving tunnel configuration..."
      if config_response=$(get_tunnel_config "$network_id" "$tunnel_id"); then
        echo "Tunnel configuration retrieved successfully!"
        echo "Processing configuration..."

        # Convert API response to CONFIG_* format and process through existing logic
        config_data=$(echo "$config_response" | process_api_config)

        # Set the config data as if it came from stdin
        echo "$config_data" | process_config_input

        # Now continue with normal processing
        return 0
      fi
    fi
  fi
}

# Process config input (either from stdin or API)
process_config_input() {
  # Read stdin and extract CONFIG_* assignments
  # Accept lines like: CONFIG_name="value"  # comment
  #                    CONFIG_name=value
  while IFS= read -r _line || [ -n "${_line:-}" ]; do
    case "$_line" in
      \#*|'') continue ;;
      *"CONFIG_"*'*'*) : ;; # ignore glob-like lines
      *"CONFIG_"*'='*)
        # Strip everything before CONFIG_
        line="${_line#*CONFIG_}"
        key="${line%%=*}"
        val="${line#*=}"
        # drop inline comments
        val="${val%%\#*}"
        key=$(trim "$key")
        val=$(dequote "$val")

        # Map to our internal vars (case-insensitive on key)
        lk=$(echo "$key" | tr '[:upper:]' '[:lower:]')
        case "$lk" in
          pubkey)        cfg_pub="$val" ;;
          privatekey)    cfg_priv="$val" ;;
          endpoint)      cfg_endpoint="$val" ;;
          address)       cfg_addr="$val" ;;
          allowedip)     cfg_allowed="$val" ;;
          port)          cfg_port="$val" ;;
          ifname)        cfg_ifname="$val" ;;
          *) : ;;
        esac
      ;;
    esac
  done
}

# Main config processing
if [ "$create_tunnel" -eq 0 ]; then
  process_config_input
fi

# Apply CLI overrides / additions
[ -n "$opt_pub" ]     && cfg_pub="$opt_pub"
[ -n "$opt_priv" ]    && cfg_priv="$opt_priv"
[ -n "$opt_addr" ]    && cfg_addr="$opt_addr"
[ -n "$opt_ifname" ]  && cfg_ifname="$opt_ifname"

# Normalize AllowedIPs from CONFIG
[ -n "$cfg_allowed" ] && cfg_allowed="$(normalize_csv "$cfg_allowed")"
# Normalize DNS if provided
[ -n "$dns" ] && dns="$(normalize_csv "$dns")"

# If user passed --allowed, treat it as ADDITIONAL networks and merge
if [ -n "$opt_allowed" ]; then
  add_norm="$(normalize_csv "$opt_allowed")"
  if [ -n "$cfg_allowed" ]; then
    cfg_allowed="$(merge_csv_unique "$cfg_allowed" "$add_norm")"
  else
    cfg_allowed="$add_norm"
  fi
fi

# Endpoint resolution: prefer --endpoint; else CONFIG_endpoint
endpoint="$cfg_endpoint"
[ -n "$opt_endpoint" ] && endpoint="$opt_endpoint"

# If port override is given, ensure endpoint has that port (replace or append)
ensure_port() {
  _ep="$1"
  _p="$2"
  case "$_ep" in
    *:*)  echo "$_ep" | sed "s/:[0-9][0-9]*/:${_p}/" ;;
    *)    echo "${_ep}:${_p}" ;;
  esac
}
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

# Write config
write_cfg() {
  {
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
    [ -n "$preshared" ] && echo "PresharedKey = $preshared"
    echo "AllowedIPs = $cfg_allowed"
    echo "PersistentKeepalive = $keepalive"
    echo "Endpoint = $endpoint"
  }
}

# Generate config text for both file output and QR code
generate_config_text() {
  {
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
    [ -n "$preshared" ] && echo "PresharedKey = $preshared"
    echo "AllowedIPs = $cfg_allowed"
    echo "PersistentKeepalive = $keepalive"
    echo "Endpoint = $endpoint"
  }
}

if [ "$out_file" = "-" ]; then
  generate_config_text
else
  # create parent dir if needed
  dir=$(dirname -- "$out_file")
  [ -n "$dir" ] && [ "$dir" != "." ] && mkdir -p -- "$dir"
  umask 077
  generate_config_text > "$out_file"
  echo "Wrote WireGuard config to: $out_file"
fi

# Generate QR code if requested
if [ -n "$qr_file" ] || [ "$qr_terminal" -eq 1 ]; then
  config_text=$(generate_config_text)

  if [ -n "$qr_file" ]; then
    generate_qr_code "$config_text" "$qr_file"
  fi

  if [ "$qr_terminal" -eq 1 ]; then
    echo "QR Code for mobile import:"
    display_qr_terminal "$config_text"
  fi
fi
