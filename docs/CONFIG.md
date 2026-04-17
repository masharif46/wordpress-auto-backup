# Configuration reference

Every knob in `/etc/wordpress-auto-backup/backup.conf`. The shipped [`config/backup.conf.example`](../config/backup.conf.example) is the authoritative template.

The file is sourced as a Bash script — quote values containing spaces.

## Contents

- [Local storage](#local-storage)
- [Retention](#retention)
- [Site selection](#site-selection)
- [What to back up](#what-to-back-up)
- [wp-cli integration](#wp-cli-integration)
- [Remote upload](#remote-upload)
- [Notifications](#notifications)
- [Permissions & secrets handling](#permissions--secrets-handling)
- [Config validation checklist](#config-validation-checklist)

## Local storage

| Variable | Default | Description |
|---|---|---|
| `BACKUP_ROOT` | `/backup/wordpress` | Parent dir — each run creates a `YYYY-MM-DD_HHMMSS` subdir. Must have room for at least one full run. |

Mount a dedicated volume here if possible. Never point `BACKUP_ROOT` at a web root — you'd race with yourself.

## Retention

| Variable | Default | Description |
|---|---|---|
| `RETENTION_DAYS` | `7` | Keep the newest N daily runs. |
| `RETENTION_WEEKLY` | `0` | Also keep the newest run from each of the last N ISO weeks. |
| `RETENTION_MONTHLY` | `0` | Also keep the newest run from each of the last N calendar months. |

The three are additive — a run kept by multiple rules counts once.

```bash
# 7 days only.
RETENTION_DAYS=7; RETENTION_WEEKLY=0; RETENTION_MONTHLY=0

# Grandfather-father-son: ~1 year of snapshots.
RETENTION_DAYS=7; RETENTION_WEEKLY=4; RETENTION_MONTHLY=12

# Paranoid: 30 days of nightlies.
RETENTION_DAYS=30
```

## Site selection

Pick **one** mode — don't set both:

### Explicit (production-recommended)

```bash
WP_SITES=(
    "/var/www/site1.example.com"
    "/var/www/site2.example.com"
    "/home/alice/public_html"
)
```

### Autodiscover

```bash
WP_AUTODISCOVER_ROOTS=(
    "/var/www"
    "/home/*/public_html"
    "/srv/http"
)
AUTODISCOVER_MAX_DEPTH=4
```

Recursively finds every `wp-config.php` under each root. Glob patterns are expanded.

## What to back up

### File archive scope

| Value | Contents |
|---|---|
| `webroot` (default) | Everything in the WordPress site directory |
| `content` | `wp-content/` + `wp-config.php` + `.htaccess` — smaller, still useful for full restore |
| `minimal` | `wp-config.php` + `wp-content/uploads` + `wp-content/mu-plugins` — for IaC setups where core/themes/plugins come from git |

Built-in excludes (all scopes): `*.log`, `error_log`, `wp-content/cache/*`, `wp-content/wflogs/*`, `wp-content/upgrade/*`, `wp-content/backups/*`, `wp-content/backup-*/*`, `wp-content/ai1wm-backups/*`, `wp-content/updraft/*`, `.DS_Store`, `Thumbs.db`, editor swap files.

Add more via `FILES_EXTRA_EXCLUDES` (space-separated list of patterns):

```bash
FILES_EXTRA_EXCLUDES="wp-content/uploads/woocommerce_uploads/* wp-content/uploads/elementor/css/*"
```

### Database dump scope

| Value | Dumped |
|---|---|
| `prefix` (default) | Only tables matching `${table_prefix}*` from `wp-config.php`. Safe when several WP installs share a database. |
| `full` | Entire database, including any non-WP tables. Use for multisite or when you're unsure about custom tables. |

## wp-cli integration

| `USE_WP_CLI` | Behaviour |
|---|---|
| `auto` (default) | Use `wp db export` if `wp` is in PATH, fall back to `mysqldump` on failure |
| `yes` | Require `wp`; hard-fail if not installed |
| `no` | Always use `mysqldump` directly |

`wp db export` is preferred for **multisite** setups — it knows about cross-network tables. For single-site WordPress it makes no meaningful difference vs. a prefix-scoped `mysqldump`.

## Remote upload

`REMOTE_DRIVER` selects the uploader:

| Value | Driver | Required |
|---|---|---|
| `rsync` | SSH + rsync | `REMOTE_RSYNC_TARGET`, optionally `REMOTE_RSYNC_SSH_KEY` |
| `s3` | AWS S3 / compatible | `REMOTE_S3_BUCKET`, AWS creds |
| `sftp` | lftp + SFTP | `REMOTE_SFTP_HOST`, `REMOTE_SFTP_USER`, `REMOTE_SFTP_PATH`, auth |
| `none` | no upload | — |

Full examples and provider endpoints: [REMOTE.md](REMOTE.md).

## Notifications

```bash
NOTIFY_ON="failure"     # success | failure | always (default: failure)
NOTIFY_EMAIL="ops@example.com,oncall@example.com"
NOTIFY_SLACK_WEBHOOK="https://hooks.slack.com/services/XXX/YYY/ZZZ"
NOTIFY_WEBHOOK_URL="https://monitoring.example.com/hooks/wp-backup"
```

Any combination can fire simultaneously. Requires `mail`/`sendmail` for email; `curl` for Slack/webhook.

Webhook JSON body:

```json
{
  "status": "success",
  "host": "web01.example.com",
  "duration_seconds": 284,
  "backup_path": "/backup/wordpress/2026-04-17_024500",
  "summary": "..."
}
```

## Permissions & secrets handling

`backup.conf` may contain SSH key paths, AWS keys, Slack webhooks. The tool checks permissions at load time and warns if loose:

```bash
sudo chown root:root /etc/wordpress-auto-backup/backup.conf
sudo chmod 600       /etc/wordpress-auto-backup/backup.conf
```

Prefer out-of-band credentials where possible:

- **AWS**: use `~/.aws/credentials` (root, `chmod 600`). The AWS CLI picks it up without the config touching the keys.
- **rsync / SFTP**: SSH keys at `/root/.ssh/*` (`0600`), referenced by path in the config.
- **MySQL**: WordPress's own `wp-config.php` is the source of truth — nothing extra needed.

## Config validation checklist

```bash
sudo bash -n /etc/wordpress-auto-backup/backup.conf          # syntax
stat -c '%a %n' /etc/wordpress-auto-backup/backup.conf       # perms (600 or 400)
sudo wordpress-auto-backup --dry-run --verbose               # exercise every path
```

A clean dry-run ends on the green "Complete" banner.
