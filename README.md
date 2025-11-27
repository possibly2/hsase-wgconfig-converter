# Harmony SASE WireGuard Config Converter v0.2

Converts Harmony SASE WireGuard Connector tunnel configurations to standard WireGuard configuration files for easy import into WireGuard clients.

This tool bridges Harmony SASE and standard WireGuard implementations, allowing you to use Harmony SASE's web interface for tunnel configuration while importing the results into any WireGuard-compatible client.

Available in two versions:
- **Shell script** (`hsase-script-to-wgcfg.sh`) - for Unix-like systems (Linux, macOS, WSL)
- **PowerShell script** (`hsase-script-to-wgcfg.ps1`) - for Windows systems

## Features

- Converts Harmony SASE `CONFIG_*` shell variables to WireGuard config format
- Supports CLI overrides for all configuration parameters
- Cross-platform: works on Linux, macOS, and Windows
- Handles multiple AllowedIPs and DNS entries
- Validates required fields before generating config
- Generates QR codes for easy mobile device import
- No external dependencies required (qrencode optional for QR codes)

## Installation

### Unix-like Systems (Linux, macOS, WSL)

1. Download the shell script:
   ```bash
    curl -O https://raw.githubusercontent.com/possibly2/hsase-wgconfig-converter/main/hsase-script-to-wgcfg.sh
   # Or clone this repository
   ```

2. Make it executable:
   ```bash
   chmod +x hsase-script-to-wgcfg.sh
   ```

### Windows Systems

1. Download the PowerShell script:
   ```powershell
    Invoke-WebRequest -Uri "https://raw.githubusercontent.com/possibly2/hsase-wgconfig-converter/main/hsase-script-to-wgcfg.ps1" -OutFile "hsase-script-to-wgcfg.ps1"
   # Or clone this repository
   ```

2. The script can be run directly with PowerShell (no additional setup required)

## Harmony SASE Configuration

Before using these scripts, you need to configure a WireGuard Connector tunnel in your Harmony SASE portal.

### Creating a WireGuard Connector Tunnel

1. **Access the Harmony SASE Portal**
   - Log in to your Harmony SASE admin portal
   - Navigate to **Networks** → **Connectors**

2. **Create New Connector**
   - Click **Add Connector**
   - Select **WireGuard** as the connector type
   - Choose **Tunnel** configuration mode

3. **Configure Connector Settings**
   - **Name**: Enter a descriptive name for your tunnel
   - **Endpoint**: Use `"0.0.0.0"` to allow connections from any IP address
   - **Local Subnets**: Define the subnets you want to route through this tunnel
     - For client connections: Use a dummy IP like `192.168.99.4/32`
     - For site-to-site: Specify your actual local network ranges

4. **Generate Configuration URL**
   - After saving the connector, Harmony SASE provides a configuration URL
   - The URL follows this format:
     ```
     https://api.{region}.sase.checkpoint.com/api/networks/{network-id}/tunnels/{tunnel-id}/wireguard-config/{unique-identifier}
     ```
   - Example: `https://api.eu.sase.checkpoint.com/api/networks/JQaIgttvbI/tunnels/xgHNzwcLqT/wireguard-config/[unique-identifier]`

### Obtaining Configuration Data

Once your WireGuard Connector is configured, you can retrieve the configuration data using curl:

```bash
curl -s https://api.{region}.sase.checkpoint.com/api/networks/{network-id}/tunnels/{tunnel-id}/wireguard-config/{unique-identifier}
```

This command returns the Harmony SASE configuration snippet that our scripts will convert to standard WireGuard format.

### Next Steps

After obtaining your configuration URL:
1. Use the shell script or PowerShell script with the URL
2. The scripts will automatically fetch and convert the configuration
3. Import the generated `wg-import.conf` file into your WireGuard client

## API Authentication

For API mode workflows, you need a Harmony SASE API key with appropriate permissions.

### Obtaining an API Key

1. **Access Harmony SASE Portal**: Log in to your Harmony SASE admin portal
2. **Navigate to API Settings**: Go to Settings → API Keys
3. **Create API Key**: Generate a new API key with the following permissions:
   - `network:read` - List networks, regions, and gateways
   - `network:write` - Create tunnels and modify network settings
4. **Set Key Environment Variable**:
   ```bash
   export HARMONY_API_KEY="your-api-key-here"
   ```

### API Regions

Available regions for API endpoints:
- `us` - United States
- `eu` - Europe (default)
- `ap` - Asia Pacific

Use the `--api-region` option or set `API_REGION` in the config file.

### Configuration File

Create `harmony-sase.conf` in the same directory as the script for persistent API settings:

```bash
# Copy the example file
cp harmony-sase.conf.example harmony-sase.conf

# Edit with your details
API_KEY="your-api-key-here"
API_REGION="eu"
```

The config file is automatically excluded from git for security. Command-line options override config file settings.

### Security notes

- Debug output redacts access/refresh tokens; avoid running with `--debug` on shared terminals.
- Keep `harmony-sase.conf` and any generated QR code images secure; QR/png files are not auto-deleted.
- Temporary API downloads are cleaned automatically after operations.

## Usage

The converter supports two workflows:

1. **Basic mode (stdin/config URL):** Configure the tunnel entirely in the Harmony SASE GUI, copy the generated WireGuard script or URL, and pipe it into the converter via stdin. No API key is required.
2. **API mode:** Supply an API key and let the CLI create/delete/export tunnels directly via the Harmony SASE API.

Both workflows ultimately emit a standard WireGuard configuration file. Route defaults are explicit—`0.0.0.0/0` (or IPv6 equivalents) are never auto-added, so include desired networks in Harmony SASE or via `--allowed`.

### API Mode: Tunnel Creation (v0.2+)

Create new WireGuard tunnels directly through the Harmony SASE API using command-line options:

```bash
./hsase-script-to-wgcfg.sh --create-tunnel --api-key "$HARMONY_API_KEY" --api-region us
```

Or create a configuration file for easier reuse:

```bash
cp harmony-sase.conf.example harmony-sase.conf
# Edit harmony-sase.conf with your API details
./hsase-script-to-wgcfg.sh --create-tunnel
```

`--api-key` is the canonical flag; `--api-token` stays available as a backwards-compatible alias.

This API-mode workflow guides you through:
1. List available networks
2. Select a region
3. Choose a gateway
4. Create a new WireGuard tunnel
5. Retrieve and convert the configuration

> In API mode the Harmony SASE GUI is only needed to issue/manage the API key—tunnel lifecycle operations happen in the CLI.

### Basic Mode (stdin/config URL)

Process existing Harmony SASE tunnel configurations that you created in the GUI:

### Unix-like Systems

```bash
curl -s [Harmony SASE WireGuard URL] | ./hsase-script-to-wgcfg.sh [options]
```

#### Options (Shell Script)

```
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
    --api-key KEY        Harmony SASE API key for API mode (alias: --api-token KEY)
    --api-region REGION  Harmony SASE API region (eu, us, etc.) [default: eu]
    --create-tunnel      API mode: create a new tunnel via Harmony SASE
    --delete-tunnel      API mode: delete one or more tunnels via Harmony SASE
    --get-tunnel-config  API mode: export an existing tunnel config via Harmony SASE
-h, --help               Show this help
```

Only one of `--create-tunnel`, `--delete-tunnel`, or `--get-tunnel-config` can be used at a time.

### Windows Systems

```powershell
# Read from file
Get-Content config.txt | .\hsase-script-to-wgcfg.ps1 [parameters]

# Or with parameters directly
.\hsase-script-to-wgcfg.ps1 -PrivateKey "key" -PublicKey "pub" -Address "10.0.0.1/32" -Endpoint "vpn.example.com:51820" -AllowedIPs "0.0.0.0/0"
```

#### Parameters (PowerShell Script)

```
-Output FILE           Output file (use "-" for stdout) [default: wg-import.conf]
-PrivateKey KEY        Override PrivateKey
-PublicKey KEY         Override Peer PublicKey
-Address CIDR          Override Interface Address (e.g., 10.0.0.2/32)
-AllowedIPs CIDRS      Add additional AllowedIPs (array). May be repeated.
-Endpoint HOST[:P]     Override Endpoint host[:port]
-Port P                Override Endpoint port (if not present in -Endpoint/CONFIG_endpoint)
-Dns LIST              Optional DNS list (comma or space separated)
-Mtu N                 Optional MTU for [Interface] [default: 1492]
-Keepalive S           PersistentKeepalive seconds [default: 25]
-PresharedKey KEY      Optional PresharedKey for [Peer]
-Ifname NAME           Optional interface name hint (not required by client)
-QrCode FILE           Generate QR code image file for mobile import
-QrTerminal            Display QR code in terminal (ASCII art)
-QrSize N              QR code pixel size [default: 256]
-Help                  Show this help
```

### Options

```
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
    --api-key KEY        Harmony SASE API key for API mode (alias: --api-token KEY)
    --api-region REGION  Harmony SASE API region (eu, us, etc.) [default: eu]
    --create-tunnel      API mode: create a new tunnel via Harmony SASE
    --delete-tunnel      API mode: delete one or more tunnels via Harmony SASE
    --get-tunnel-config  API mode: export an existing tunnel config via Harmony SASE
-h, --help               Show this help
```

Only one of `--create-tunnel`, `--delete-tunnel`, or `--get-tunnel-config` can be used at a time.

## Examples

### Harmony SASE Configuration Examples

#### Using Harmony SASE Configuration URL:
```bash
# Fetch and convert Harmony SASE configuration
curl -s "https://api.eu.sase.checkpoint.com/api/networks/JQaIgttvbI/tunnels/xgHNzwcLqT/wireguard-config/abc123" | ./hsase-script-to-wgcfg.sh
```

#### With QR Code Generation for Mobile:
```bash
# Generate config and QR code for mobile import
curl -s "https://api.eu.sase.checkpoint.com/api/networks/JQaIgttvbI/tunnels/xgHNzwcLqT/wireguard-config/abc123" | \
  ./hsase-script-to-wgcfg.sh --qr-code mobile-config.png
```

#### PowerShell with Harmony SASE URL:
```powershell
# Using Invoke-WebRequest to fetch configuration
$ConfigUrl = "https://api.eu.sase.checkpoint.com/api/networks/JQaIgttvbI/tunnels/xgHNzwcLqT/wireguard-config/abc123"
Invoke-WebRequest -Uri $ConfigUrl -UseBasicParsing | Select-Object -ExpandProperty Content | .\hsase-script-to-wgcfg.ps1
```

### Basic usage with Harmony SASE URL:
```bash
curl -s "https://your-harmony-sase-url.com/wg-config" | ./hsase-script-to-wgcfg.sh
# Outputs: wg-import.conf
```

### Output to stdout:
```bash
curl -s "https://your-harmony-sase-url.com/wg-config" | ./hsase-script-to-wgcfg.sh -o -
```

### Override endpoint and add DNS:
```bash
curl -s "https://your-harmony-sase-url.com/wg-config" | \
  ./hsase-script-to-wgcfg.sh --endpoint vpn.example.com:51820 --dns "8.8.8.8,1.1.1.1"
```

### Add additional allowed IPs:
```bash
curl -s "https://your-harmony-sase-url.com/wg-config" | \
  ./hsase-script-to-wgcfg.sh --allowed "192.168.1.0/24,10.10.0.0/16"
```

### Manual testing with sample input:
```bash
echo 'CONFIG_privateKey="your-private-key-here"
CONFIG_pubKey="server-public-key-here"
CONFIG_address="10.0.0.2/32"
CONFIG_allowedIP="0.0.0.0/0"
CONFIG_endpoint="vpn.example.com:51820"' | ./hsase-script-to-wgcfg.sh
```

### Generate QR code for mobile import:
```bash
curl -s "https://your-harmony-sase-url.com/wg-config" | \
  ./hsase-script-to-wgcfg.sh --qr-code mobile-config.png
```

### API mode – tunnel creation
```bash
./hsase-script-to-wgcfg.sh --create-tunnel --api-key "$HARMONY_API_KEY" --api-region eu
```

This API-mode workflow guides you through:
1. Selecting a network
2. Choosing a region
3. Picking a gateway
4. Creating the tunnel
5. Generating the WireGuard configuration

Use `--delete-tunnel` or `--get-tunnel-config` for the other API-mode workflows (removing tunnels or exporting existing configs). The Harmony GUI is only needed to manage your API key in these scenarios; all tunnel actions occur via CLI.

### Display QR code in terminal:
```bash
curl -s "https://your-harmony-sase-url.com/wg-config" | \
  ./hsase-script-to-wgcfg.sh --qr-terminal
```

### Windows PowerShell Examples

#### Basic usage with config file:
```powershell
Get-Content config.txt | .\hsase-script-to-wgcfg.ps1
# Outputs: wg-import.conf
```

#### Output to stdout:
```powershell
Get-Content config.txt | .\hsase-script-to-wgcfg.ps1 -Output -
```

#### Override endpoint and add DNS:
```powershell
Get-Content config.txt | .\hsase-script-to-wgcfg.ps1 -Endpoint "vpn.example.com:51820" -Dns "8.8.8.8,1.1.1.1"
```

#### Add additional allowed IPs:
```powershell
Get-Content config.txt | .\hsase-script-to-wgcfg.ps1 -AllowedIPs "192.168.1.0/24", "10.10.0.0/16"
```

#### Manual testing with inline config:
```powershell
@"
CONFIG_privateKey="your-private-key-here"
CONFIG_pubKey="server-public-key-here"
CONFIG_address="10.0.0.2/32"
CONFIG_allowedIP="0.0.0.0/0"
CONFIG_endpoint="vpn.example.com:51820"
"@ | .\hsase-script-to-wgcfg.ps1
```

#### Generate QR code for mobile import:
```powershell
Get-Content config.txt | .\hsase-script-to-wgcfg.ps1 -QrCode "mobile-config.png"
```

#### Display QR code in terminal:
```powershell
Get-Content config.txt | .\hsase-script-to-wgcfg.ps1 -QrTerminal
```

## Input Format

The scripts expect Harmony SASE WireGuard configuration in the format returned by the Harmony SASE API:
```
CONFIG_privateKey="your-private-key"
CONFIG_pubKey="server-public-key"
CONFIG_address="10.0.0.2/32"
CONFIG_allowedIP="0.0.0.0/0"
CONFIG_endpoint="vpn.example.com:51820"
CONFIG_port="51820"          # optional
CONFIG_ifname="wg0"          # optional
```

**Note:** This format is automatically provided by Harmony SASE when you configure a WireGuard Connector tunnel in the admin portal.

## Output Format

Generates a standard WireGuard configuration file:
```ini
# Generated by ./hsase-script-to-wgcfg.sh on [timestamp] (UTC)

[Interface]
PrivateKey = your-private-key
Address = 10.0.0.2/32
DNS = 8.8.8.8,1.1.1.1
MTU = 1492

[Peer]
PublicKey = server-public-key
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
Endpoint = vpn.example.com:51820
```

## Requirements

### Unix-like Systems
- POSIX-compliant shell (sh, dash, bash, etc.)
- Standard Unix utilities: sed, awk, tr, date
- No external dependencies

### Windows Systems
- Windows PowerShell 5.1+ or PowerShell Core 6+
- No external dependencies

## QR Code Generation

The scripts can generate QR codes containing the complete WireGuard configuration for easy import into mobile WireGuard apps (iOS/Android).

### QR Code Requirements

#### Unix-like Systems
- `qrencode` command-line tool (install with `brew install qrencode` on macOS or `apt install qrencode` on Linux)

#### Windows Systems
- `QRCodeGenerator` PowerShell module (automatically installed if missing)

### Mobile Import Process

1. Generate QR code using `--qr-code` or `-QrCode` option
2. Open WireGuard app on mobile device
3. Select "Scan QR Code" or "Import from QR Code"
4. Scan the generated QR code image
5. Save the tunnel configuration

**Note:** QR codes contain sensitive key material. Ensure the generated QR code images are handled securely and deleted after use.

## Error Handling

The script validates that all required fields are present:
- PrivateKey
- Address
- PublicKey
- Endpoint
- AllowedIPs

If any required fields are missing, it provides helpful error messages with hints on how to provide them via CLI options.

## Security Notes

- Generated config files are created with restrictive permissions (umask 077)
- Private keys should be handled securely and not stored in plain text
- The script does not transmit any data - it only processes local input

## Harmony SASE Integration

This tool is designed to work seamlessly with Harmony SASE WireGuard Connector tunnels:

### Supported Features
- ✅ Automatic configuration fetching from Harmony SASE API
- ✅ Conversion of Harmony SASE format to standard WireGuard config
- ✅ QR code generation for mobile device import
- ✅ All Harmony SASE configuration parameters supported
- ✅ Endpoint and routing configuration preservation

### Configuration Flow
1. **Configure Tunnel in Harmony SASE Portal**
   - Set up WireGuard Connector with desired parameters
   - Note the configuration URL provided by Harmony SASE

2. **Generate WireGuard Config**
   - Use the provided scripts with the Harmony SASE URL
   - Scripts automatically fetch and convert configuration

3. **Import and Connect**
   - Import generated config into WireGuard client
   - Connect to establish secure tunnel to Harmony SASE

### Troubleshooting Harmony SASE Integration

**Configuration URL Issues:**
- Verify the URL format matches the Harmony SASE API pattern
- Ensure you have proper permissions to access the configuration
- Check that the tunnel is active in Harmony SASE portal

**Configuration Parsing Errors:**
- Ensure the Harmony SASE tunnel is properly configured
- Verify all required parameters are set in the portal
- Check for special characters in configuration values
