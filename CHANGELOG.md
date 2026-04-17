# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.0] - 2026-04-17

### Added
- Initial public release.
- Main orchestrator `backup-wordpress.sh` with a 5-phase run:
  pre-flight → discovery → per-site backup → upload → rotation.
- Library modules: `common.sh`, `discovery.sh`, `database.sh`,
  `files.sh`, `rotation.sh`, `remote.sh`, `notify.sh`.
- Two discovery modes: explicit `WP_SITES` list or recursive
  `WP_AUTODISCOVER_ROOTS` with glob and depth control.
- Dual `wp-config.php` parser: PHP CLI (preferred, handles every
  valid PHP syntax) with regex fallback.
- Database phase picks `wp db export` (wp-cli) when available,
  `mysqldump` otherwise. Multisite-aware via wp-cli.
- DB dump scope: `prefix` (default, scoped to site's `table_prefix`)
  or `full`.
- Files archive scope: `webroot` (default), `content`, or `minimal`
  (for IaC setups).
- Built-in excludes for caches, logs, and known third-party
  backup-plugin output (ai1wm, updraft, wp-content/backups).
- Retention with daily + weekly (ISO) + monthly rules. Safeguard
  refuses to delete anything not under `BACKUP_ROOT` matching the
  timestamp pattern.
- Remote upload drivers: `rsync`, `s3` (AWS + any S3-compatible),
  `sftp` (via lftp), `none`.
- Notifications: email (`mail`/`sendmail`), Slack webhook, generic
  JSON webhook.
- Installer `scripts/install.sh` — local and `curl | bash`, optional
  nightly cron.
- Verifier `scripts/verify.sh` — walks manifest.tsv, gunzip/tar-tests
  every artifact.
- Restorer `scripts/restore-site.sh` — full-site, DB-only, or
  files-only restore with automatic owner-fixup and pre-restore
  rename.
- Fully commented `config/backup.conf.example`.
- Documentation: `README.md`, `INSTALL.md`, `USAGE.md`, `CONFIG.md`,
  `CRON.md`, `REMOTE.md`, `RESTORE.md`, `TROUBLESHOOTING.md`,
  `FAQ.md`, `CONTRIBUTING.md`, `SECURITY.md`.
- ShellCheck GitHub Actions workflow.
- Dependabot weekly updates.
- Bug-report + feature-request issue templates.
- MIT license.

### Known limitations
- No client-side encryption yet. Use encrypted storage at rest.
- Regex fallback for `wp-config.php` only handles the default
  single-line `define()` format. Install `php-cli` for custom layouts
  (Bedrock, Roots, `.env`-backed configs).
- `wp-cli` export requires WordPress to be bootable — a fatal PHP
  error in a plugin makes the tool fall back to `mysqldump`
  automatically.
