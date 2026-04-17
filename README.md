# wordpress-auto-backup

Server-side, **plugin-free** backups for every WordPress installation on a Linux host. Parses `wp-config.php` directly (or uses `wp-cli` if available), dumps the database, archives the files, rotates old snapshots, and optionally ships the result off-site.

No WordPress admin access needed. No plugin install. Works on any server — cPanel, Plesk, bare Nginx/Apache, Docker host, managed VPS — as long as you can SSH in.

[![ShellCheck](https://github.com/masharif46/wordpress-auto-backup/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/masharif46/wordpress-auto-backup/actions/workflows/shellcheck.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](./LICENSE)

---

## Table of Contents

- [Why plugin-free?](#why-plugin-free)
- [What it does](#what-it-does)
- [What it does NOT do](#what-it-does-not-do)
- [Requirements](#requirements)
- [Quick start (5 minutes)](#quick-start-5-minutes)
- [Install](#install)
- [Configuration](#configuration)
  - [Explicit site list](#explicit-site-list)
  - [Autodiscovery](#autodiscovery)
  - [Full config reference](#full-config-reference)
- [Usage](#usage)
  - [CLI flags](#cli-flags)
  - [Running from cron](#running-from-cron)
  - [Backing up a single site ad-hoc](#backing-up-a-single-site-ad-hoc)
  - [DB-only or files-only runs](#db-only-or-files-only-runs)
- [Backup layout on disk](#backup-layout-on-disk)
- [How the DB is dumped](#how-the-db-is-dumped)
- [How the files are archived](#how-the-files-are-archived)
- [Remote storage](#remote-storage)
- [Retention & rotation](#retention--rotation)
- [Notifications](#notifications)
- [Verifying a backup](#verifying-a-backup)
- [Restoring a backup](#restoring-a-backup)
- [Multisite (WPMU) support](#multisite-wpmu-support)
- [WooCommerce / heavy sites](#woocommerce--heavy-sites)
- [Troubleshooting](#troubleshooting)
- [FAQ](#faq)
- [Project layout](#project-layout)
- [Contributing](#contributing)
- [Security](#security)
- [License](#license)

---

## Why plugin-free?

WordPress backup plugins (UpdraftPlus, BackupBuddy, All-in-One WP Migration, Duplicator, etc.) all do their work **inside PHP**, which means:

- They're subject to PHP's `max_execution_time` and memory limits — large sites often half-fail.
- They add attack surface (every plugin is a potential vulnerability).
- They depend on WordPress itself being healthy. If WP won't boot, the plugin can't back up.
- They're slow — PHP iterating a 30 GB site is orders of magnitude slower than `tar` + `mysqldump`.

Server-side backups run outside PHP, as root, via the OS-native tools. They don't care if WordPress is broken, they finish in minutes, and the result is a plain `.tar.gz` + `.sql.gz` you can restore with standard Unix tools anywhere.

## What it does

For each nightly run, for every WordPress site the tool discovers, it produces **one self-contained directory** containing:

1. **`db.sql.gz`** — the site's MySQL/MariaDB database, dumped with `--single-transaction --quick --routines --triggers --events --hex-blob`. Scoped to `${table_prefix}*` by default (safe when several WP installs share a database); full-DB mode is available.
2. **`files.tar.gz`** — the site's files. Three scopes: full webroot (default), `wp-content/` + config, or a minimal uploads+mu-plugins+config set for IaC setups.
3. Top-level **`manifest.tsv`** listing every artifact (`site`, `kind`, `size`, `path`) so `verify.sh` and `restore-site.sh` can work with no guesswork.

Then:

4. Uploads the run off-site via `rsync`, AWS S3 / S3-compatible, or SFTP.
5. Rotates old runs with a daily + weekly + monthly retention policy.
6. Notifies via email, Slack webhook, or a generic JSON webhook on failure (or always, if you prefer).

## What it does NOT do

- **Doesn't install or require any WordPress plugin.** Zero footprint inside WordPress.
- **Doesn't modify WordPress.** It only reads files and runs `SELECT` queries (via `mysqldump`).
- **Doesn't do incremental or deduplicating backups.** Every run is a full dump. Pair with `restic` if you need incrementals.
- **Doesn't encrypt at rest** (yet). Use encrypted volumes / SSE S3 / LUKS on the remote side for now.

## Requirements

- **OS**: any Linux with Bash 4.2+ — tested on AlmaLinux 9, RHEL 9, Rocky 9, Ubuntu 22.04+, Debian 12+. Works on older distros too.
- **Tools**: `tar`, `gzip`, `mysqldump`, plus `rsync`/`aws`/`lftp` for the remote driver you pick. `php` (CLI) optional but **strongly recommended** for reliable `wp-config.php` parsing. `wp-cli` optional but lets DB exports handle multisite + custom DB_HOST quirks automatically.
- **Access**: read access to every WordPress root (including `wp-config.php`) and the MySQL user listed in each site's `wp-config.php`. Easiest as `root`.
- **Disk**: enough free space on `BACKUP_ROOT` for at least one full run per retained snapshot.

## Quick start (5 minutes)

```bash
# On your server, as root:
git clone https://github.com/masharif46/wordpress-auto-backup.git /opt/wordpress-auto-backup
cd /opt/wordpress-auto-backup
sudo ./scripts/install.sh --cron

# Configure which sites to back up:
sudo vi /etc/wordpress-auto-backup/backup.conf
# Either uncomment WP_SITES with your paths, or set WP_AUTODISCOVER_ROOTS.

# Dry-run first:
sudo /usr/local/sbin/wordpress-auto-backup --dry-run --verbose

# Real run:
sudo /usr/local/sbin/wordpress-auto-backup

# Verify:
sudo /opt/wordpress-auto-backup/scripts/verify.sh \
    /backup/wordpress/$(ls -1 /backup/wordpress | tail -1)
```

Cron runs the backup every night at 02:45.

## Install

### Method 1 — installer script (recommended)

```bash
# From a local checkout:
git clone https://github.com/masharif46/wordpress-auto-backup.git
cd wordpress-auto-backup
sudo ./scripts/install.sh            # prompts about cron
sudo ./scripts/install.sh --cron     # install cron, no prompt
sudo ./scripts/install.sh --no-cron  # skip cron

# From the internet:
curl -fsSL https://raw.githubusercontent.com/masharif46/wordpress-auto-backup/main/scripts/install.sh \
  | sudo bash -s -- --cron
```

### Method 2 — manual

```bash
sudo mkdir -p /opt/wordpress-auto-backup /etc/wordpress-auto-backup /var/log/wordpress-auto-backup
sudo chmod 700 /etc/wordpress-auto-backup /var/log/wordpress-auto-backup
sudo git clone https://github.com/masharif46/wordpress-auto-backup.git /opt/wordpress-auto-backup
sudo chmod +x /opt/wordpress-auto-backup/backup-wordpress.sh /opt/wordpress-auto-backup/scripts/*.sh
sudo ln -s /opt/wordpress-auto-backup/backup-wordpress.sh /usr/local/sbin/wordpress-auto-backup
sudo cp /opt/wordpress-auto-backup/config/backup.conf.example \
       /etc/wordpress-auto-backup/backup.conf
sudo chmod 600 /etc/wordpress-auto-backup/backup.conf
```

More detail and upgrade/uninstall: [docs/INSTALL.md](docs/INSTALL.md).

## Configuration

Everything lives in **one file**: `/etc/wordpress-auto-backup/backup.conf`. It's sourced as Bash. The full commented template is at [`config/backup.conf.example`](config/backup.conf.example).

### Explicit site list

Preferred for production — predictable, auditable:

```bash
WP_SITES=(
    "/var/www/site1.example.com"
    "/var/www/site2.example.com"
    "/home/alice/public_html"
)
```

### Autodiscovery

Handy for shared hosting or dev boxes where sites come and go:

```bash
WP_AUTODISCOVER_ROOTS=(
    "/var/www"
    "/home/*/public_html"
    "/srv/http"
)
AUTODISCOVER_MAX_DEPTH=4
```

The tool recursively scans each root and treats every directory containing a `wp-config.php` as a site. Globs are expanded.

You can use **either** mode, not both. If both are set, `WP_SITES` wins.

### Full config reference

See [docs/CONFIG.md](docs/CONFIG.md) for every option with examples. Highlights:

```bash
BACKUP_ROOT="/backup/wordpress"
RETENTION_DAYS=7
RETENTION_WEEKLY=4
RETENTION_MONTHLY=6

FILES_SCOPE="webroot"         # webroot | content | minimal
DB_DUMP_SCOPE="prefix"        # prefix | full
USE_WP_CLI="auto"             # auto | yes | no

REMOTE_DRIVER="rsync"         # rsync | s3 | sftp | none
REMOTE_RSYNC_TARGET="backup@nas.example.com:/srv/backups/wordpress"

NOTIFY_ON="failure"
NOTIFY_EMAIL="ops@example.com"
```

## Usage

### CLI flags

```
sudo wordpress-auto-backup [OPTIONS]

  --config FILE        Path to backup.conf (default: /etc/wordpress-auto-backup/backup.conf)
  --site PATH          Back up exactly one WP install at PATH (ignores config list)
  --dry-run            Show what would happen, change nothing on disk
  --force              Proceed past non-critical pre-flight failures
  --db-only            Dump databases only (skip file archives)
  --files-only         Archive files only (skip DB dumps)
  --no-upload          Skip the remote upload step
  --verbose, -v        Enable debug-level logging
  --version            Print version and exit
  --help, -h           Print help and exit
```

### Running from cron

The installer drops this at `/etc/cron.d/wordpress-auto-backup`:

```cron
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
45 2 * * * root /usr/local/sbin/wordpress-auto-backup --config /etc/wordpress-auto-backup/backup.conf >/dev/null 2>&1
```

More patterns (twice daily, off-peak windows, concurrency guards, systemd timers): [docs/CRON.md](docs/CRON.md).

### Backing up a single site ad-hoc

Useful before a risky plugin update or theme deploy:

```bash
sudo wordpress-auto-backup --site /var/www/blog.example.com --no-upload
```

This ignores `WP_SITES` / `WP_AUTODISCOVER_ROOTS` and just backs up the one path.

### DB-only or files-only runs

```bash
# Quick DB snapshot before running SQL migrations:
sudo wordpress-auto-backup --db-only --no-upload

# Files-only — useful if you just re-deployed a theme/plugin and want
# filesystem parity elsewhere:
sudo wordpress-auto-backup --files-only
```

## Backup layout on disk

```
/backup/wordpress/
├── 2026-04-17_024500/
│   ├── site1.example.com/
│   │   ├── db.sql.gz
│   │   └── files.tar.gz
│   ├── site2.example.com/
│   │   ├── db.sql.gz
│   │   └── files.tar.gz
│   ├── blog.example.com/
│   │   ├── db.sql.gz
│   │   └── files.tar.gz
│   └── manifest.tsv
├── 2026-04-16_024500/
└── 2026-04-15_024500/
```

`manifest.tsv`:

```
site1.example.com	db	28M	/backup/wordpress/2026-04-17_024500/site1.example.com/db.sql.gz
site1.example.com	files	1.2G	/backup/wordpress/2026-04-17_024500/site1.example.com/files.tar.gz
...
```

## How the DB is dumped

For each site:

1. `wp-config.php` is parsed — **via `php -r` if PHP is installed** (handles every edge case: constants defined in included files, conditional blocks, `WP_CONFIG_PATH` overrides). Falls back to a regex parser if PHP isn't available.
2. If `USE_WP_CLI=auto|yes` and `wp` is in PATH, uses **`wp db export`** — this respects multisite, custom DB_HOST formats, and runs as the site's file-owner.
3. Otherwise `mysqldump` is invoked with credentials from `wp-config.php`, parsing `DB_HOST` forms like `host`, `host:3306`, `host:/var/run/mysqld/mysqld.sock`.
4. Flags: `--single-transaction --quick --routines --triggers --events --hex-blob --skip-lock-tables --default-character-set=utf8mb4`. Non-blocking for readers and writers on InnoDB.
5. If `DB_DUMP_SCOPE=prefix` (default), only tables matching the site's `table_prefix` are dumped — safe when multiple WordPress installs share a database.

## How the files are archived

Three scopes via `FILES_SCOPE`:

| Scope | Contents | Typical size |
|---|---|---|
| `webroot` (default) | everything in the site dir | full size |
| `content` | `wp-content/` + `wp-config.php` + `.htaccess` | excludes WP core (~15 MB saved) |
| `minimal` | `wp-config.php` + `wp-content/uploads` + `wp-content/mu-plugins` | smallest — for IaC setups where core/themes/plugins are re-deployed from git |

Built-in excludes: caches (`wp-content/cache`, `wflogs`, `upgrade`), known third-party backup plugin output dirs (`ai1wm-backups`, `updraft`, `backup-*`), `*.log`, `error_log`, editor cruft (`.DS_Store`, `Thumbs.db`, `*.swp`).

Add more via `FILES_EXTRA_EXCLUDES` in the config.

## Remote storage

Same three drivers as a standard backup tool — pick `REMOTE_DRIVER` in `backup.conf`:

- **`rsync`** — SSH + rsync to any server with key-based access. Simplest.
- **`s3`** — AWS S3 or any S3-compatible (Wasabi, Backblaze B2 S3 gateway, DigitalOcean Spaces, MinIO).
- **`sftp`** — lftp-driven parallel SFTP for hosting plans with SFTP-only access.
- **`none`** — skip upload; keep backups local.

Full setup (IAM policies, SSH key lockdown, lifecycle rules, provider endpoints): [docs/REMOTE.md](docs/REMOTE.md).

## Retention & rotation

Three knobs, all additive:

```bash
RETENTION_DAYS=7        # keep newest 7 daily runs
RETENTION_WEEKLY=4      # + newest of each of the last 4 ISO weeks
RETENTION_MONTHLY=12    # + newest of each of the last 12 calendar months
```

Rotation runs at the **end** of each backup, so a successful new run exists before old ones are removed. A safety guard refuses to delete any directory that isn't under `BACKUP_ROOT` and doesn't match the `YYYY-MM-DD_HHMMSS` timestamp pattern — a misconfigured `BACKUP_ROOT` cannot wipe user data.

## Notifications

```bash
NOTIFY_ON="failure"                                         # success|failure|always
NOTIFY_EMAIL="ops@example.com,oncall@example.com"
NOTIFY_SLACK_WEBHOOK="https://hooks.slack.com/services/XXX/YYY/ZZZ"
NOTIFY_WEBHOOK_URL="https://monitoring.example.com/hooks/wp-backup"
```

Any combination. Email needs a local `mail` or `sendmail`. Slack/webhook need `curl`.

Body (text) or JSON POST (webhook):

```
wordpress-auto-backup SUCCESS
host      : web01.example.com
date      : Fri Apr 17 02:52:41 UTC 2026
duration  : 284s
sites     : 6
artifacts : 12
size      : 4.7G
path      : /backup/wordpress/2026-04-17_024500
log       : /var/log/wordpress-auto-backup/backup-20260417-024500.log
```

## Verifying a backup

```bash
sudo ./scripts/verify.sh /backup/wordpress/2026-04-17_024500
```

Walks the manifest, gunzip-tests every `*.gz`, `tar -tzf`s every `*.tar.gz`, and prints a `[ OK ]` / `[FAIL]` per artifact. Exits non-zero if anything fails — drop it in cron / monitoring:

```cron
50 3 * * * root /opt/wordpress-auto-backup/scripts/verify.sh \
    /backup/wordpress/$(ls -1 /backup/wordpress | tail -1) \
    || echo "Backup verify failed" | mail -s "WP backup verify FAIL" ops@example.com
```

## Restoring a backup

```bash
sudo ./scripts/restore-site.sh \
    --backup /backup/wordpress/2026-04-17_024500/blog.example.com \
    --target /var/www/blog.example.com
```

The helper:

1. Renames the existing target to `<dir>.pre-restore-<timestamp>` (skip with `--keep-existing`).
2. Extracts the files archive into the target.
3. Reads the restored `wp-config.php` and loads the DB dump into the DB named there.
4. `chown -R`s the restored tree to match `wp-config.php`'s owner (or `--owner user:group`).

`--db-only` and `--files-only` let you do partial restores. Full walkthrough and manual-restore fallback: [docs/RESTORE.md](docs/RESTORE.md).

## Multisite (WPMU) support

When `MULTISITE` is `true` in `wp-config.php`, the tool detects it and (if `USE_WP_CLI=auto|yes`) uses `wp db export` which correctly handles cross-network tables. With `USE_WP_CLI=no` you should set `DB_DUMP_SCOPE=full` so that multi-network tables aren't missed.

## WooCommerce / heavy sites

A typical WooCommerce site with 50k orders and a few GB of `wp-content/uploads` backs up cleanly. Recommended tweaks in `backup.conf`:

```bash
FILES_SCOPE="webroot"              # keep everything
DB_DUMP_SCOPE="prefix"             # don't carry third-party DB bloat
FILES_EXTRA_EXCLUDES="wp-content/uploads/woocommerce_uploads/*"
```

For very large `uploads/` dirs you may want to sync that separately with `rsync` rather than re-archive it nightly — see [docs/FAQ.md](docs/FAQ.md).

## Troubleshooting

Quick checks first:

```bash
sudo cat /var/log/wordpress-auto-backup/backup-*.log | tail -80
sudo bash -n /etc/wordpress-auto-backup/backup.conf
sudo wordpress-auto-backup --dry-run --verbose
```

Common issues and fixes (full list in [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)):

| Symptom | Fix |
|---|---|
| `Could not parse DB credentials from wp-config.php` | Install PHP CLI (`dnf install -y php-cli` or `apt install -y php-cli`). The regex fallback only handles vanilla `wp-config.php`. |
| `mysqldump: Access denied` | Confirm the `DB_USER`/`DB_PASSWORD` in `wp-config.php` actually work: `mysql -u<USER> -p<PASS> <DB> -e 'SELECT 1'`. |
| `No WordPress installations found` | Either your `WP_SITES` list is empty or `WP_AUTODISCOVER_ROOTS` doesn't contain any `wp-config.php`. Test: `find /var/www -name wp-config.php`. |
| Silent cron runs | cron's `PATH` doesn't include `/usr/local/sbin`. Use the shipped cron entry verbatim. |

## FAQ

**Does it work without root?** Yes, **if** the running user can read every site's files and `wp-config.php`. In practice root is simplest.

**Does it need to know the DB root password?** No — it uses each site's own `DB_USER` from `wp-config.php`.

**What if I have 200 sites?** The discovery pass is O(n). Dumping is serial today. A 200-site run typically takes 15–60 min depending on total data size. Use `--site` in parallel cron jobs if you need faster.

**Can I exclude `wp-content/uploads/`?** Yes — set `FILES_SCOPE=minimal` or add to `FILES_EXTRA_EXCLUDES`.

**Is there a GUI?** No — this tool is CLI-first. Point something like Netdata / Grafana at the log file for dashboards.

More: [docs/FAQ.md](docs/FAQ.md).

## Project layout

```
wordpress-auto-backup/
├── backup-wordpress.sh                  # entry point
├── lib/
│   ├── common.sh                        # logging, helpers, pre-flight
│   ├── discovery.sh                     # find sites, parse wp-config.php
│   ├── database.sh                      # wp-cli / mysqldump per site
│   ├── files.sh                         # tar per site
│   ├── rotation.sh                      # retention policy
│   ├── remote.sh                        # rsync / S3 / SFTP
│   └── notify.sh                        # email / Slack / webhook
├── scripts/
│   ├── install.sh                       # installer (curl|bash supported)
│   ├── verify.sh                        # verify a backup
│   └── restore-site.sh                  # restore one site
├── config/
│   └── backup.conf.example
├── docs/
│   ├── INSTALL.md, USAGE.md, CONFIG.md
│   ├── CRON.md, REMOTE.md, RESTORE.md
│   ├── TROUBLESHOOTING.md, FAQ.md, CONTRIBUTING.md
├── .github/workflows/shellcheck.yml
├── CHANGELOG.md
├── LICENSE
├── Makefile
├── README.md
└── SECURITY.md
```

## Contributing

PRs welcome. CI gate is ShellCheck-clean at `warning` severity. See [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md).

## Security

Please report vulnerabilities privately — see [SECURITY.md](SECURITY.md).

## License

[MIT](./LICENSE).
