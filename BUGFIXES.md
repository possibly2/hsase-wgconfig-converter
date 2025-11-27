# Bug Fixes Applied to hsase-script-to-wgcfg.sh

## Date: 2025-11-04

### Shellcheck Style and Warning Fixes

#### 1. Direct Exit Code Checks (SC2181)
**Problem**: Multiple instances used indirect exit code checking with `[ $? -ne 0 ]`, which is less idiomatic and potentially error-prone.

**Fix**: Replaced indirect checks with direct command execution in conditional statements:
- Line 678: `if ! selected_network=$(select_from_list "Available Networks:" "$@") || [ -z "$selected_network" ]; then`
- Line 719: `if ! selected_region=$(select_from_list "Available Regions:" "$@") || [ -z "$selected_region" ]; then`
- Line 759: `if ! selected_gateway=$(select_from_list "Available Gateways:" "$@") || [ -z "$selected_gateway" ]; then`
- Line 819: `if ! remote_subnets=$(echo "$local_networks" | tr ',' '\n' | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//' | jq -R . | jq -s . 2>/dev/null); then`

**Result**: Code is now more readable, follows POSIX shell best practices, and passes shellcheck SC2181 checks.

#### 2. Removed Unused Variable (SC2034)
**Problem**: Variable `tunnel_type` was assigned values ("client" or "router") but never used, flagged as dead code.

**Fix**: Removed `tunnel_type` assignments and associated confirmation echo statements from tunnel type selection logic. The logic for setting `remote_subnets` remains intact.

**Result**: Cleaner code with no unused variables, passes shellcheck SC2034 check.

#### 3. Added Route Collection from Other Tunnels
**Problem**: WireGuard configurations only included routes from the specific tunnel being created, missing routes from other tunnels in the same network that should be accessible.

**Fix**: Added `collect_network_routes()` function to extract `leftAllowedIP` arrays from all other WireGuard tunnels in the network, then merge them into the `AllowedIPs` field.

**Implementation**:
- New function parses network JSON to collect routes from other tunnels
- Handles API responses wrapped in `{"data": [...]}` or direct arrays
- Filters for tunnels with non-empty `leftAllowedIP` arrays
- Routes are deduplicated and merged with current tunnel's routes
- Debug logging shows route collection process and API response structure
- Fallback to current tunnel routes if jq unavailable or parsing fails

**Result**: Generated WireGuard configs now include all accessible routes in the network, enabling full connectivity without manual route configuration.

#### 4. Fixed Function Definition Order
**Problem**: `merge_csv_unique: command not found` error due to helper functions defined after `interactive_create_tunnel()`, causing undefined function calls.

**Fix**: Moved all helper functions (`trim`, `dequote`, `normalize_csv`, `csv_to_lines`, `merge_csv_unique`, `generate_qr_code`, `display_qr_terminal`) to before the argument parsing and `interactive_create_tunnel()` definition.

**Result**: All functions are defined before use, preventing "command not found" errors.

#### 5. Fixed JSON Structure Detection in Route Collection Debug Query
**Problem**: The debug query for detecting API response structure failed when the Harmony SASE `/v2.1/networks` endpoint returned a direct JSON array instead of an object with `.data` wrapper, causing jq errors and preventing proper route collection from other tunnels.

**Root Cause**: The jq query `if .data then "Response wrapped in .data" else "Direct array response" end` assumed the root JSON was always an object, but the API can return direct arrays like `[{"id": "..."}, ...]`, causing "Cannot index array with string" errors.

**Fix**: Updated the debug query to check JSON type before accessing `.data`:
```sh
# Before (line 901):
echo "$updated_networks_json" | jq -r 'if .data then "Response wrapped in .data" else "Direct array response" end' >&2

# After:
echo "$updated_networks_json" | jq -r 'if type == "object" and .data then "Response wrapped in .data" else "Direct array response" end' >&2
```

**Result**: Debug logging now works correctly for both API response formats, allowing route collection to proceed without jq errors and find all expected routes from other tunnels in the network.

#### 6. Fixed Shellcheck SC2086 Variable Quoting Warning
**Problem**: Shellcheck flagged SC2086 warning about unquoted variable `$network_id` in jq command, potentially allowing globbing and word splitting.

**Fix**: Properly quoted the variable in the jq filter:
```sh
# Before (line 902):
jq -r 'if .data then .data[] else .[] end | select(.id == "'$network_id'") | .regions[].instances[].tunnels | length'

# After:
jq -r 'if .data then .data[] else .[] end | select(.id == "'"$network_id"'") | .regions[].instances[].tunnels | length'
```

**Result**: Code now passes shellcheck SC2086 check without warnings, maintaining proper variable expansion while preventing globbing issues.

#### 7. Fixed Function Definition Order for merge_csv_unique
**Problem**: `merge_csv_unique: command not found` error on line 951 because helper functions were defined after the `interactive_create_tunnel()` function that calls them.

**Root Cause**: Shell functions must be defined before they are used. The CSV processing functions (`trim`, `dequote`, `normalize_csv`, `csv_to_lines`, `merge_csv_unique`) were defined at the end of the file but called within `interactive_create_tunnel()`.

**Fix**: Moved all CSV helper functions to before the `interactive_create_tunnel()` function definition:
- `trim()` - line ~650
- `dequote()` - line ~655  
- `normalize_csv()` - line ~665
- `csv_to_lines()` - line ~672
- `merge_csv_unique()` - line ~677

**Result**: All functions are now defined before use, eliminating "command not found" errors during tunnel creation with route collection.

#### 8. Improved Debug Output Robustness for Tunnel Counting
**Problem**: JQ command for counting tunnels in debug output was failing with "jq error", providing no useful information about network structure.

**Fix**: Enhanced debug output with:
1. Added `try ... catch` to the tunnel counting jq command to handle JSON structure variations gracefully
2. Added additional debug check to verify if the target network exists in the JSON response
3. Made jq error handling more robust with fallback messages

**Result**: Debug output now provides better diagnostics - shows whether the network exists in JSON and handles jq parsing errors more gracefully, aiding troubleshooting of API response issues.

#### 9. Fixed JQ Debug Command Errors in Route Collection
**Problem**: Debug output showed "jq error" for network existence and tunnel count checks, despite route collection working correctly, indicating JQ syntax issues in debug commands.

**Root Cause**: Complex inline JQ commands with nested conditionals and variable interpolation were failing due to quoting issues and overly complex syntax, while the working `collect_network_routes()` function used simpler, more robust multi-line JQ filters.

**Fix**: Simplified debug JQ commands to match the proven pattern from `collect_network_routes()`:
1. **Consistent network_selector**: Define `$network_selector` variable once, matching the logic in `collect_network_routes()`
2. **Simplified network existence check**: 
   ```bash
   # Before (complex inline):
   jq -r 'if .data then (.data[] | select(.id == "'"$network_id"'") | "found") else (.[] | select(.id == "'"$network_id"'") | "found") end // "not found"'
   
   # After (simplified):
   jq -r "$network_selector | select(.id == \"$network_id\") | \"found\" // empty"
   ```
3. **Simplified tunnel count**:
   ```bash
   # Before (complex with try/catch):
   jq -r 'if .data then .data[] else .[] end | select(.id == "'"$network_id"'") | try (.regions[].instances[].tunnels | length) catch "jq error"'
   
   # After (direct):
   jq -r "$network_selector | select(.id == \"$network_id\") | .regions[].instances[].tunnels | length"
   ```

**Result**: Debug output now shows meaningful information ("found"/"not found" for network existence, actual tunnel counts or "count failed"), eliminating generic "jq error" messages while maintaining compatibility with both API response formats.

#### 10. Enhanced Route Collection with Filtering and Debug
**Problem**: Route collection was incomplete and lacked proper filtering of generic routes like `0.0.0.0/0`, with insufficient debug output to diagnose which tunnels contribute routes.

**Root Cause**: The `collect_network_routes()` function collected routes correctly from `leftAllowedIP` but didn't filter out unwanted generic routes, and debug output didn't show detailed tunnel information.

**Fix**: 
1. **Added Route Filtering**: Modified `collect_network_routes()` to exclude `0.0.0.0/0` routes:
```bash
# Before: Basic collection
select(.id != "$current_tunnel_id" and has("leftAllowedIP") and (.leftAllowedIP | length) > 0) | .leftAllowedIP[]

# After: With generic route filtering
select(.id != "$current_tunnel_id" and has("leftAllowedIP") and (.leftAllowedIP | length) > 0) |
.leftAllowedIP[] |
select(. != "0.0.0.0/0")
```

2. **Enhanced Debug Output**: Added detailed tunnel analysis showing each tunnel's type and leftAllowedIP content:
```bash
echo "DEBUG: Detailed tunnel analysis:" >&2
echo "$updated_networks_json" | jq -r "
  $network_selector | select(.id == \"$network_id\") |
  .regions[].instances[].tunnels[] |
  select(.id != \"$current_tunnel_id\") |
  \"  Tunnel \(.id) (\(.type)): leftAllowedIP=\(.leftAllowedIP // [] | join(\",\"))\"
" >&2
```

**Result**: Routes collected ONLY from `leftAllowedIP` fields as specified, with generic routes filtered out. Enhanced debug output shows exactly which tunnels have which routes, enabling better troubleshooting of route collection issues.

#### 11. Fixed Unbound Variable Error in Debug Output
**Problem**: Script crashed with "current_tunnel_id: unbound variable" error during tunnel creation debug output.

**Root Cause**: The debug section attempted to use `$current_tunnel_id` which is only defined as a parameter inside the `collect_network_routes()` function, but the debug code runs in the `interactive_create_tunnel()` function scope where the variable is named `$tunnel_id`.

**Fix**: Corrected variable reference in debug JQ query:
```bash
# Before (causing unbound variable error):
select(.id != \"$current_tunnel_id\") |

# After (using correct variable name):
select(.id != \"$tunnel_id\") |
```

**Result**: Debug output now works correctly without variable scope errors, providing detailed tunnel analysis information.

---

## Date: 2025-10-31

### Critical Issues Fixed

#### 1. JWT Token Re-authentication Loop
**Problem**: When passing a JWT token via `--api-token`, the script would detect it correctly in `verify_api_access()` but then `get_access_token()` would attempt to exchange it again on every API call, causing constant "Token expired or invalid. Refreshing..." messages.

**Root Cause**: The JWT detection logic was in `verify_api_access()` but not in `get_access_token()`, so every call to `api_call()` would trigger a re-authentication attempt.

**Fix**: Moved JWT detection to the beginning of `get_access_token()` function:
```sh
get_access_token() {
  # Check if api_key is already an access token (JWT)
  if echo "$api_key" | grep -q '^eyJ'; then
    if [ "$debug_api" = "1" ]; then
      echo "DEBUG: Using provided JWT token directly" >&2
    fi
    access_token="$api_key"
    return 0
  fi
  # ... rest of function
}
```

**Result**: JWT tokens are now properly detected and reused without unnecessary re-authentication attempts.

---

#### 2. Network List Parsing and Menu Display
**Problem**: After fetching networks via API, the script would get stuck because:
- `get_networks()` was returning raw JSON instead of parsed network list
- `interactive_create_tunnel()` was using hardcoded dummy networks instead of actual API data

**Root Cause**: The `get_networks()` function had a comment saying "would need jq in real implementation" but just echoed raw JSON response.

**Fix**: 
1. Enhanced `get_networks()` to properly parse JSON:
```sh
get_networks() {
  if ! response=$(api_call "GET" "/v2.1/networks" ""); then
    echo "ERROR: Failed to get networks" >&2
    return 1
  fi

  # Extract network names and IDs
  if command -v jq >/dev/null 2>&1; then
    # Use jq if available for proper JSON parsing
    echo "$response" | jq -r '.[] | select(.id and .name) | "\(.name) (id: \(.id))"'
  else
    # Fallback: basic awk extraction for POSIX compatibility
    echo "$response" | tr '{},[]' '\n' | 
      awk -F'"' '
        /"id"[[:space:]]*:[[:space:]]*"/ { for(i=1;i<=NF;i++) if($i=="id") id=$(i+2) }
        /"name"[[:space:]]*:[[:space:]]*"/ { for(i=1;i<=NF;i++) if($i=="name") name=$(i+2) }
        (id && name) { print name " (id: " id ")"; id=""; name="" }
      '
  fi
}
```

2. Updated `interactive_create_tunnel()` to use real API data:
```sh
# Convert newline-separated list to positional arguments for menu
set -- $(echo "$networks" | sed '/^[[:space:]]*$/d')

if [ $# -eq 0 ]; then
  echo "ERROR: No networks available" >&2
  return 1
fi

# Display menu and get selection
if ! selected_network=$(select_from_list "Available Networks:" "$@"); then
  return 1
fi

# Extract network ID from selection
network_id=$(echo "$selected_network" | sed -n 's/.*id:[[:space:]]*\([^)]*\)).*/\1/p')
```

**Result**: The script now properly parses network data from the API and displays real networks in the interactive menu.

---

### Testing Recommendations

1. **Test with JWT token**:
   ```bash
   ./hsase-script-to-wgcfg.sh --api-token "eyJ..." --create-tunnel
   ```
   Should see "✓ Access token ready" without any "Token expired or invalid" messages.

2. **Test with API key**:
   ```bash
   ./hsase-script-to-wgcfg.sh --api-token "your-api-key" --create-tunnel
   ```
   Should exchange the key for a token once and reuse it.

3. **Test network listing**:
   The script should now display actual networks from your Harmony SASE environment instead of dummy data.

4. **Enable debug mode** to see detailed API interactions:
   ```bash
   ./hsase-script-to-wgcfg.sh --api-token "..." --create-tunnel --debug
   ```

---

### Additional Notes

- Both `jq` (preferred) and POSIX `awk` fallback are supported for JSON parsing
- The script maintains POSIX shell compatibility (no bashisms)
- JWT tokens starting with "eyJ" are automatically detected and used directly
- API keys are exchanged for bearer tokens only once per execution
