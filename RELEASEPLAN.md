# Release Plan for v0.2

## 1. Code Structure Cleanup ✅
- Separate shared helpers from workflow-specific logic (Basic vs API mode)
- Reorganize file sections: globals, helpers, Basic-mode processing, API-mode workflows
- Break large API functions into smaller helpers and consolidate repeated network/tunnel selection steps

## 2. CLI & Usage Consistency ✅
- Audit and standardize help text (`--api-key` vs `--api-token`, mode descriptions)
- Ensure usage banner documents Basic mode and API mode, plus mutual-exclusion rules
- Confirm option descriptions mention routing defaults (e.g., `0.0.0.0/0` not auto-added)

## 3. Logging & Error Handling ✅
- Centralize `--debug` output (common helper for API calls, file writes, route merging)
- Review API error paths: actionable messages, optional retry for transient failures
- Verify temp-file cleanup and failure handling across workflows

## 4. Security Evaluation ✅
- Review handling of secrets/API keys (stdin mode vs API mode) and ensure no accidental logging
- Verify temp files and QR outputs are deleted or documented for secure disposal
- Evaluate AllowedIPs sanitization (no `0.0.0.0/0` unless requested) and document best practices
- Confirm PowerShell script disclaimer notes limited feature set and untested status

## 5. Testing & Validation ✅
- Add lightweight regression script or documented steps for Basic mode and API mode
- Mock `api_call` in tests (or provide instructions) to verify create/delete/export logic without live API
- Update AGENTS.md/testing instructions accordingly

## 6. Documentation & Release Notes ✅
- Keep README and docs/ HTML in sync (workflow tables, routing caveats, PowerShell status)
- Add final "What’s new in v0.2" summary before tagging release
- Double-check screenshots/links (config URLs, API references)

## 7. Final QA & Tagging
- Run `shellcheck`, `sh hsase-script-to-wgcfg.sh --help`, and manual smoke tests for each workflow
- Confirm CHANGELOG entry for v0.2 (date, highlights)
- Tag release and prepare artifacts once all above items are complete
