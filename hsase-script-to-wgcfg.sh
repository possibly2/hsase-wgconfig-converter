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

# Optional CLI overrides
opt_priv=""
opt_pub=""
opt_addr=""
opt_allowed=""      # now accumulates and is merged with CONFIG_allowedIP
opt_endpoint=""
opt_port=""
opt_ifname=""

usage() {
  cat <<EOF
Usage: curl -s [Harmony SASE WireGuard URL] | $0 [options]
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
    -h|--help)          usage; exit 0 ;;
    *)                  echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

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
