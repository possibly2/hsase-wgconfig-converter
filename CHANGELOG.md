# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.2.0] - 2025-10-31

### Added
- Version information in script headers
- Comprehensive edge case testing for error handling
- CHANGELOG.md for tracking changes

### Changed
- Updated project title to include version v0.2

### Tested
- All required field validation
- CLI override functionality
- Multiple AllowedIPs handling
- DNS and PresharedKey options
- QR code generation
- File permission security (umask 077)

## [0.1.0] - 2025-10-XX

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