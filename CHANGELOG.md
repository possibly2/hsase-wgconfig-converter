# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.2.0] - 2025-11-26

### Added
- Token-redacted debug logging to avoid leaking secrets in API traces
- Temp-file tracking/cleanup for API downloads to reduce residue on disk
- Regression checklist documented in `AGENTS.md`
- Interactive tunnel deletion via `--delete-tunnel` (multi-select with confirmation)
- Interactive config export via `--get-tunnel-config`, reusing the same merge/output logic as creation
- General `--debug` flag and richer logging around config parsing and file writes

### Changed
- Async status polling now uses neutral messaging (works for create/delete)
- Config downloads now use the documented `wireguard-config/{token}` endpoint and process scripts safely from temp files
- AllowedIPs normalization strips comments/`0.0.0.0/0` and merges additional tunnel routes deterministically
- CLI/docs now prefer `--api-key` and reference `--debug`; `--api-token`/`--debug-api` retained as aliases
- Output files from interactive flows are prefixed with `hsase-` and include sanitized tunnel names

### Fixed
- DELETE API calls now send an empty JSON body to avoid 400 responses
- jq selector for tunnel listings updated for compatibility with jq 1.8
- Prevented `set -e` from skipping config writes by ensuring `generate_config_text` returns success
- Properly parse raw script responses (non-JSON) when downloading configs
- Sanitized AllowedIPs merging to avoid comment fragments in output

## [0.1.0] - 2025-10-31

### Added
- Initial release of Harmony SASE WireGuard Config Converter
- Shell script version for Unix-like systems
- PowerShell script version for Windows
- QR code generation for mobile import
- Comprehensive documentation
- Cross-platform support

### Features
- Converts Harmony SASE CONFIG_* format to standard WireGuard config
- CLI overrides for all configuration parameters
- Multiple AllowedIPs support
- DNS configuration
- MTU and Keepalive settings
- PresharedKey support
</new_content>
</rewrite_file
</rewrite_file