# AGENTS.md

## Build/Lint/Test Commands

### Shell Script Version
- **Lint**: `shellcheck hsase-script-to-wgcfg.sh`
- **Test single script**: `sh hsase-script-to-wgcfg.sh --help` (basic functionality test with POSIX sh)
- **Basic mode testing**: Pipe sample CONFIG_* input (stdin/config URL workflow): `echo 'CONFIG_privateKey="test"' | sh hsase-script-to-wgcfg.sh -o -`
- **API mode – creation**: Create `harmony-sase.conf` with valid API_KEY and API_REGION, then run `sh hsase-script-to-wgcfg.sh --create-tunnel --debug` for full tunnel creation workflow testing
- **API mode – deletion**: Use the same config and run `sh hsase-script-to-wgcfg.sh --delete-tunnel --debug` to exercise tunnel deletion
- **API mode – export**: Validate download workflow with `sh hsase-script-to-wgcfg.sh --get-tunnel-config --debug`

### PowerShell Script Version
- **Test single script**: `.\hsase-script-to-wgcfg.ps1 -Help` (basic functionality test)
- **Manual testing**: Pipe sample CONFIG_* input to test parsing: `'CONFIG_privateKey="test"' | .\hsase-script-to-wgcfg.ps1 -Output -`

## Quick Regression Checklist (v0.2)
- `shellcheck hsase-script-to-wgcfg.sh`
- Basic mode: `echo 'CONFIG_privateKey="test"\nCONFIG_pubKey="pub"\nCONFIG_address="10.0.0.2/32"\nCONFIG_allowedIP="10.0.0.0/24"\nCONFIG_endpoint="vpn.example.com:51820"' | sh hsase-script-to-wgcfg.sh -o -`
- CLI help: `sh hsase-script-to-wgcfg.sh --help` (check Basic/API wording and mutual-exclusion note)
- API create: with `harmony-sase.conf` populated, run `sh hsase-script-to-wgcfg.sh --create-tunnel --debug` (accept defaults)
- API export: `sh hsase-script-to-wgcfg.sh --get-tunnel-config --debug` (select a known tunnel)
- API delete: `sh hsase-script-to-wgcfg.sh --delete-tunnel --debug` (delete a test tunnel; confirms async status handling)
## Code Style Guidelines

### Shell Script Conventions
- Use POSIX sh (no bashisms) - script must run on any POSIX shell
- Use `set -eu` for strict error handling
- Functions use lowercase with underscores: `my_function()`
- Variables use lowercase with underscores: `my_variable`
- Constants use uppercase: `MY_CONSTANT`
- Quote all variable expansions: `"$variable"`
- Use `printf` instead of `echo` for portability
- Error messages go to stderr: `echo "error" >&2`

### Imports and Dependencies
- No external dependencies - pure POSIX shell
- Use only built-in shell utilities (sed, awk, tr, etc.)

### Error Handling
- Exit with non-zero status on errors
- Use `set -e` to fail fast on command errors
- Validate required inputs before processing
- Provide helpful error messages with hints

### Formatting
- 2-space indentation
- Functions have opening brace on same line
- Comments start with # and describe purpose
- Long lines broken for readability
- Consistent spacing around operators

### Naming Conventions
- Functions: snake_case, descriptive names
- Variables: snake_case, descriptive names
- CLI options: --kebab-case for long options
- Internal vars: cfg_* prefix for parsed config values

### Types and Safety
- All variables treated as strings (shell limitation)
- Use parameter expansion for defaults: `${var:-default}`
- Validate numeric inputs where needed
- Trim whitespace from user inputs
