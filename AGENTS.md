# AGENTS.md

## Build/Lint/Test Commands

### Shell Script Version
- **Lint**: `shellcheck hsase-script-to-wgcfg.sh`
- **Test single script**: `./hsase-script-to-wgcfg.sh --help` (basic functionality test)
- **Manual testing**: Pipe sample CONFIG_* input to test parsing: `echo 'CONFIG_privateKey="test"' | ./hsase-script-to-wgcfg.sh -o -`

### PowerShell Script Version
- **Test single script**: `.\hsase-script-to-wgcfg.ps1 -Help` (basic functionality test)
- **Manual testing**: Pipe sample CONFIG_* input to test parsing: `'CONFIG_privateKey="test"' | .\hsase-script-to-wgcfg.ps1 -Output -`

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