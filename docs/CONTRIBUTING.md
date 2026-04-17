# Contributing

## Contents

- [Scope](#scope)
- [Getting set up](#getting-set-up)
- [Code style](#code-style)
- [Testing](#testing)
- [Submitting a PR](#submitting-a-pr)
- [Filing a bug report](#filing-a-bug-report)
- [Release process](#release-process)

## Scope

In-scope:

- Bug fixes for existing features.
- More robust `wp-config.php` parsing (especially for Bedrock / Roots / non-standard layouts).
- Additional S3-compatible providers / upload drivers.
- Incremental or deduplicating backup modes (e.g. `restic` / `borg` integration as an alternative driver).
- Documentation improvements.
- CI / ShellCheck cleanup.

Out-of-scope (for now):

- Rewrites in another language.
- Features that require a daemon, background process, or web UI.
- WordPress plugin — the whole design philosophy is plugin-free.
- Bundling our own PHP interpreter.

If you're unsure, open a discussion first.

## Getting set up

```bash
git clone https://github.com/masharif46/wordpress-auto-backup.git
cd wordpress-auto-backup

# Run ShellCheck (same config as CI):
shellcheck -S warning backup-wordpress.sh lib/*.sh scripts/*.sh

# Syntax-check every script:
for f in backup-wordpress.sh lib/*.sh scripts/*.sh; do bash -n "$f" || echo "FAIL: $f"; done
```

For end-to-end testing you'll want a disposable VM with:

- LAMP or LEMP stack (MariaDB/MySQL, Apache/Nginx, PHP).
- At least one WordPress install.
- `php-cli`, `wp-cli`, `tar`, `gzip`, `rsync`, `mysql-client`.

A minimal `docker-compose.yml` for local testing is on the roadmap.

## Code style

Same conventions as `cpanel-auto-backup`:

- `set -Eeuo pipefail` + `IFS=$'\n\t'` at the top of top-level scripts only.
- Library files (`lib/*.sh`) are **sourced**, not executed — don't set the above there.
- Use `log_info`/`log_warn`/`log_error`/`log_debug` — no raw `echo` / `printf` to stdout or stderr in normal code paths.
- Prefer `run_cmd`/`safe_cmd` over raw `eval` to respect dry-run mode.
- Quote variables (`"${foo}"`).
- `[[ ... ]]` over `[ ... ]`.
- Bash 4.2+ target — associative arrays and `mapfile` are fine. `${var,,}` is fine too.
- Comments: explain **why**, not what.

## Testing

No automated suite — it's an ops tool, mocking `mysqldump` / `tar` / `wp-cli` / `rsync` costs more than it earns. Instead:

1. **ShellCheck** gates merges at `warning` severity. CI runs on every push.
2. **`--dry-run --verbose` must succeed** on a real WP install after any non-trivial change. Attach the dry-run log to your PR.
3. For changes affecting a specific phase, run that phase in isolation:
   ```bash
   sudo ./backup-wordpress.sh --db-only --verbose       # database.sh
   sudo ./backup-wordpress.sh --files-only --verbose    # files.sh
   ```

Regression checklist for discovery/parser changes:

- [ ] Vanilla `wp-config.php` with single-line `define()` — PHP parser works.
- [ ] Vanilla `wp-config.php` — regex fallback works when PHP not installed.
- [ ] Bedrock-style (`wp-config.php` requires `.env`) — PHP parser works.
- [ ] Multisite (`MULTISITE=true`) — flagged correctly.
- [ ] Custom `table_prefix` (e.g. `custom_`) — DB dump scope correct.
- [ ] Autodiscover across nested directories — no duplicates.

## Submitting a PR

1. Fork, branch off `main`. Name like `fix/something` or `feat/something`.
2. One logical change per PR.
3. Commit messages: Conventional Commits (`fix:`, `feat:`, `docs:`, `chore:`, `ci:`). First line ≤ 72 chars.
4. Update [CHANGELOG.md](../CHANGELOG.md) under `[Unreleased]`.
5. If adding a config option, update [CONFIG.md](CONFIG.md) **and** `config/backup.conf.example`.
6. If adding a remote driver, update [REMOTE.md](REMOTE.md) and [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

## Filing a bug report

A good report has:

- Version: `wordpress-auto-backup --version`.
- OS and distro.
- Stack: WordPress version (`wp --path=<site> core version`), PHP version, MySQL/MariaDB version.
- Relevant `backup.conf` with credentials redacted.
- Last 50 lines of the latest run log.
- What you expected vs. what happened.

See [TROUBLESHOOTING → Collecting a support bundle](TROUBLESHOOTING.md#collecting-a-support-bundle).

## Release process

1. Merge everything destined for release into `main`.
2. Bump `SCRIPT_VERSION` in `backup-wordpress.sh`.
3. Move `[Unreleased]` entries in `CHANGELOG.md` under a new `[X.Y.Z] - YYYY-MM-DD` heading.
4. Commit: `chore: release vX.Y.Z`.
5. Tag (annotated): `git tag -a vX.Y.Z -m "vX.Y.Z — one-line summary"`.
6. `git push && git push --tags`.
7. On GitHub, **Releases → Draft a new release**, pick the tag, paste the changelog section.

Semver:

- **patch** — bug fixes, docs, internal refactors.
- **minor** — new feature, new config option, new driver. Existing configs still work.
- **major** — breaking config change, removed CLI flag, renamed paths.
