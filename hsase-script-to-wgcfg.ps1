# Harmony SASE WireGuard Config Converter v0.2 - PowerShell Version
# Converts Harmony SASE WireGuard configuration snippets to WireGuard config files
# Compatible with Windows PowerShell and PowerShell Core

param(
    [string]$Output = "wg-import.conf",
    [string]$PrivateKey,
    [string]$PublicKey,
    [string]$Address,
    [string[]]$AllowedIPs = @(),
    [string]$Endpoint,
    [int]$Port,
    [string]$Dns,
    [int]$Mtu = 1492,
    [int]$Keepalive = 25,
    [string]$PresharedKey,
    [string]$Ifname,
    [switch]$QrTerminal,
    [string]$QrCode,
    [int]$QrSize = 3,
    [switch]$Help
 )

if ($Help) {
    Write-Host @"
Usage: .\hsase-script-to-wgcfg.ps1 [options]

Options:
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
    -QrTerminal            Display QR code in terminal (requires qrencode)
    -QrCode FILE           Save QR code as PNG image (requires qrencode)
    -QrSize N              QR code size factor [default: 3]
    -Help                  Show this help

Examples:
    # Read from stdin (pipe input)
    Get-Content config.txt | .\hsase-script-to-wgcfg.ps1

    # With parameters
    .\hsase-script-to-wgcfg.ps1 -PrivateKey "key" -PublicKey "pub" -Address "10.0.0.1/32" -Endpoint "vpn.example.com:51820" -AllowedIPs "0.0.0.0/0"

"@
    exit 0
}

# Helper functions
function Trim-String {
    param([string]$InputString)
    return $InputString.Trim()
}

function Dequote-String {
    param([string]$InputString)
    $trimmed = Trim-String $InputString
    if ($trimmed.StartsWith('"') -and $trimmed.EndsWith('"')) {
        return $trimmed.Substring(1, $trimmed.Length - 2)
    }
    if ($trimmed.StartsWith("'") -and $trimmed.EndsWith("'")) {
        return $trimmed.Substring(1, $trimmed.Length - 2)
    }
    return $trimmed
}

function Normalize-Csv {
    param([string]$InputString)
    # Replace commas and newlines with spaces, then normalize spaces
    $normalized = $InputString -replace ',', ' ' -replace '\n', ' '
    $normalized = $normalized -replace '\s+', ' '
    return Trim-String $normalized
}

function Merge-CsvUnique {
    param([string]$BaseCsv, [string]$AddCsv)

    $allItems = @()

    # Add base items
    if ($BaseCsv) {
        $baseItems = (Normalize-Csv $BaseCsv) -split '\s+' | Where-Object { $_ }
        $allItems += $baseItems
    }

    # Add additional items
    if ($AddCsv) {
        $addItems = (Normalize-Csv $AddCsv) -split '\s+' | Where-Object { $_ }
        $allItems += $addItems
    }

    # Remove duplicates while preserving order
    $uniqueItems = @()
    $seen = @{}
    foreach ($item in $allItems) {
        $trimmed = Trim-String $item
        if ($trimmed -and -not $seen.ContainsKey($trimmed)) {
            $seen[$trimmed] = $true
            $uniqueItems += $trimmed
        }
    }

    return $uniqueItems -join ','
}

function Ensure-Port {
    param([string]$Endpoint, [int]$Port)

    if ($Endpoint -match ':') {
        # Replace existing port
        return $Endpoint -replace ':\d+$', ":$Port"
    } else {
        # Add port
        return "$Endpoint`:$Port"
    }
}

# Read input from stdin if available
$inputLines = @()
if ($MyInvocation.ExpectingInput) {
    $inputLines = $input
} else {
    # Try to read from pipeline
    try {
        $inputLines = $input
    } catch {
        # No input available
    }
}

# Parse CONFIG_* values from input
$cfgValues = @{
    pubkey = ""
    privatekey = ""
    endpoint = ""
    address = ""
    allowedip = ""
    port = ""
    ifname = ""
}

foreach ($line in $inputLines) {
    $line = Trim-String $line
    if ($line -match '^#' -or $line -eq "") { continue }
    if ($line -notmatch 'CONFIG_') { continue }

    # Extract CONFIG_name=value
    if ($line -match 'CONFIG_([^=]+)=(.*)') {
        $key = $matches[1]
        $value = $matches[2]

        # Remove inline comments
        $value = $value -replace '#.*$', ''
        $value = Dequote-String $value
        $key = Trim-String $key

        # Map to our internal vars (case-insensitive)
        $lowerKey = $key.ToLower()
        switch ($lowerKey) {
            "pubkey" { $cfgValues.pubkey = $value }
            "privatekey" { $cfgValues.privatekey = $value }
            "endpoint" { $cfgValues.endpoint = $value }
            "address" { $cfgValues.address = $value }
            "allowedip" { $cfgValues.allowedip = $value }
            "port" { $cfgValues.port = $value }
            "ifname" { $cfgValues.ifname = $value }
        }
    }
}

# Apply CLI overrides
if ($PrivateKey) { $cfgValues.privatekey = $PrivateKey }
if ($PublicKey) { $cfgValues.pubkey = $PublicKey }
if ($Address) { $cfgValues.address = $Address }
if ($Ifname) { $cfgValues.ifname = $Ifname }

# Normalize AllowedIPs from CONFIG
$cfgAllowed = ""
if ($cfgValues.allowedip) {
    $cfgAllowed = (Normalize-Csv $cfgValues.allowedip) -replace '\s+', ','
}

# Handle additional AllowedIPs from CLI
$additionalAllowed = ""
if ($AllowedIPs) {
    $additionalAllowed = $AllowedIPs -join ','
}

if ($additionalAllowed) {
    if ($cfgAllowed) {
        $cfgAllowed = Merge-CsvUnique $cfgAllowed $additionalAllowed
    } else {
        $cfgAllowed = Merge-CsvUnique "" $additionalAllowed
    }
}

# Normalize DNS if provided
$normalizedDns = ""
if ($Dns) {
    $normalizedDns = (Normalize-Csv $Dns) -replace '\s+', ','
}

# Endpoint resolution: prefer CLI override, else CONFIG_endpoint
$endpoint = $cfgValues.endpoint
if ($Endpoint) { $endpoint = $Endpoint }

# Handle port override
if ($Port) {
    if (-not $endpoint -and $cfgValues.endpoint) {
        $endpoint = $cfgValues.endpoint
    }
    if ($endpoint) {
        $endpoint = Ensure-Port $endpoint $Port
    }
} elseif ($cfgValues.port) {
    if ($endpoint -and $endpoint -notmatch ':') {
        $endpoint = "$endpoint`:$($cfgValues.port)"
    }
}

# Validate required fields
$missing = @()
if (-not $cfgValues.privatekey) { $missing += "PrivateKey" }
if (-not $cfgValues.address) { $missing += "Address" }
if (-not $cfgValues.pubkey) { $missing += "PublicKey" }
if (-not $endpoint) { $missing += "Endpoint" }
if (-not $cfgAllowed) { $missing += "AllowedIPs" }

if ($missing.Count -gt 0) {
    Write-Error "ERROR: Missing required fields: $($missing -join ', ')"
    Write-Error "Hint: add via -PrivateKey/-PublicKey/-Address/-AllowedIPs/-Endpoint [-Port]"
    exit 2
}

# Generate config content
$configContent = @"
# Generated by hsase-script-to-wgcfg.ps1 on $(Get-Date -Format "yyyy-MM-dd HH:mm:ss") (UTC)
"@

if ($cfgValues.ifname) {
    $configContent += "`n# Interface name hint: $($cfgValues.ifname)"
}

$configContent += @"

[Interface]
PrivateKey = $($cfgValues.privatekey)
Address = $($cfgValues.address)
"@

if ($normalizedDns) {
    $configContent += "`nDNS = $normalizedDns"
}

if ($Mtu) {
    $configContent += "`nMTU = $Mtu"
}

$configContent += @"

[Peer]
PublicKey = $($cfgValues.pubkey)
"@

if ($PresharedKey) {
    $configContent += "`nPresharedKey = $PresharedKey"
}

$configContent += @"
AllowedIPs = $cfgAllowed
PersistentKeepalive = $Keepalive
Endpoint = $endpoint
"@

# Output the config
if ($Output -eq "-") {
    Write-Output $configContent
} else {
    # Create parent directory if needed
    $outputDir = Split-Path $Output -Parent
    if ($outputDir -and -not (Test-Path $outputDir)) {
        New-Item -ItemType Directory -Path $outputDir -Force | Out-Null
    }

    # Write with restrictive permissions (PowerShell doesn't have umask, but we can try)
    try {
        $configContent | Out-File -FilePath $Output -Encoding UTF8 -Force
        Write-Host "Wrote WireGuard config to: $Output"
    } catch {
        Write-Error "Failed to write config file: $_"
        exit 1
    }
}

# Generate QR code if requested
if ($QrTerminal -or $QrCode) {
    # Check if qrencode is available
    try {
        $null = Get-Command qrencode -ErrorAction Stop
    } catch {
        Write-Error "ERROR: qrencode not found. Install qrencode to generate QR codes."
        Write-Error "On Windows: choco install qrencode or scoop install qrencode"
        exit 1
    }

    # Generate QR code
    if ($QrTerminal) {
        try {
            & qrencode -t ANSIUTF8 -s $QrSize -o - $configContent
        } catch {
            Write-Error "Failed to generate QR code in terminal: $_"
            exit 1
        }
    }

    if ($QrCode) {
        try {
            & qrencode -s $QrSize -o $QrCode $configContent
            Write-Host "Saved QR code to: $QrCode"
        } catch {
            Write-Error "Failed to save QR code: $_"
            exit 1
        }
    }
}