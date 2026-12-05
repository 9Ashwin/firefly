# Changelog

All notable changes to Firefly are documented in this file.

## [0.2.5] - 2026-12-05

### Changed
- **Antigravity (`agy`)**: Migrated quota fetching from legacy `agy -p "/usage" --print-timeout 20s` text/TSV parsing to the dedicated `agy usage --json` subcommand (requires `agy >= 1.5.22`), eliminating conversation turn overhead and fragile table parsing.
- **Fractional Quota Precision**: Parse `remaining_fraction` directly with 0.1% precision (`(fraction * 1000).rounded() / 10`) and classify structured `window` keys (`5h` / `weekly` / `monthly`) with label fallback while preserving `--log-file` active account extraction and stale-replica protection.

### Removed
- Removed legacy `agy -p "/usage"` CLI invocation and text/TSV row parsing from `AgyParser` and `AgentCLIRunner`.

## [0.2.4] - 2026-12-03

### Fixed
- **Antigravity (`agy`)**: Isolated quota history series per active account email (extracted via `--log-file` / CLI logs) so switching accounts updates quotas immediately, and added two-poll confirmation for persistent earlier windows when account identity is unavailable.
- Displayed active account email in provider card headers and refreshed Claude Code account discovery from `.claude.json`.

## [0.2.3] - 2026-11-30

### Fixed
- **Codex (`codex`)**: Detected custom third-party relay providers (`requiresOpenaiAuth: false` / `~/.codex/config.toml`) cleanly as neutral `API` status notes, enforced `initialize` handshake ordering, accumulated raw UTF-8 bytes, and added `rateLimitsByLimitId` fallback.

## [0.2.2] - 2026-11-30

### Fixed
- **Codex (`codex`)**: Hardened `codex app-server` NDJSON newline framing, added `~/.codex/sessions/**/*.jsonl` rollout fallback, and broadened CLI path discovery (`nvm`, `volta`, `bun`, `pnpm`, `asdf`, `mise`, `Codex.app`).

## [0.2.1] - 2026-11-30

### Added
- Menu bar wing-flutter hover animation, light pearl-white app icon, dark/light Retina preview screenshots, monthly window classification, and automatic staging `.app` cleanup after packaging.

## [0.2.0] - 2026-11-30

### Added
- Rebranded to **Firefly** with multi-agent support (`agy`, `codex`, `claude`), frosted glass UI with tabs and collapsible cards, burn-down sparklines, and built-in GitHub Release auto-updater.

## [0.1.0] - 2026-11-30

### Added
- Initial release with macOS Universal DMG/ZIP packaging and Antigravity menu bar quota monitor.
