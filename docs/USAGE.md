# Usage

## Contents

- [One-line cheat sheet](#one-line-cheat-sheet)
- [CLI reference](#cli-reference)
- [Exit codes](#exit-codes)
- [Typical workflows](#typical-workflows)
  - [Nightly fire-and-forget](#nightly-fire-and-forget)
  - [Pre-deploy safety snapshot](#pre-deploy-safety-snapshot)
  - [Single-site ad-hoc backup](#single-site-ad-hoc-backup)
  - [Backup just before a WP core / plugin update](#backup-just-before-a-wp-core--plugin-update)
- [Environment variables](#environment-variables)
- [Progress & monitoring](#progress--monitoring)
- [Interpreting the output](#interpreting-the-output)

## One-line cheat sheet

```bash
sudo wordpress-auto-backup                              # full run, default config
sudo wordpress-auto-backup --dry-run --verbose          # see what it would do
sudo wordpress-auto-backup --db-only                    # databases only
sudo wordpress-auto-backup --files-only                 # files only
sudo wordpress-auto-backup --site /var/www/one          # one site, ad-hoc
sudo wordpress-auto-backup --no-upload                  # skip remote upload
sudo wordpress-auto-backup --config /path/alt.conf      # custom config file
```

## CLI reference

```
sudo wordpress-auto-backup [OPTIONS]

  --config FILE        Path to backup.conf (default: /etc/wordpress-auto-backup/backup.conf)
  --site PATH          Back up one WP install at PATH (ignores config site list)
  --dry-run            Show what would happen, change nothing on disk
  --force              Proceed past non-critical pre-flight failures
                       (low disk space, non-root, etc.)
  --db-only            Dump databases only (skip file archives)
  --files-only         Archive files only (skip DB dumps)
  --no-upload          Skip the remote upload step; backups remain local
  --verbose, -v        Log DEBUG-level messages
  --version            Print version and exit
  --help, -h           Print usage and exit
```

## Exit codes

| Code | Meaning |
|---|---|
| `0` | Success |
| `2` | Not root (only when required) |
| `4` | Required tool missing (tar, gzip, mysqldump) |
| `5` | Insufficient free space on `BACKUP_ROOT` and `--force` not passed |
| `6` | Config file not found or unreadable |
| `64` | Invalid CLI argument |
| other | Propagated from an internal step (see the log) |

## Typical workflows

### Nightly fire-and-forget

The default shipped cron entry:

```cron
45 2 * * * root /usr/local/sbin/wordpress-auto-backup --config /etc/wordpress-auto-backup/backup.conf >/dev/null 2>&1
```

Once `backup.conf` is set up, the tool runs itself nightly. Per-run logs in `/var/log/wordpress-auto-backup/`.

### Pre-deploy safety snapshot

Take an ad-hoc backup immediately before a risky deploy, without touching nightly rotation:

```bash
sudo install -m 600 /etc/wordpress-auto-backup/backup.conf /root/wp-deploy-snap.conf
sudo sed -i 's|^BACKUP_ROOT=.*|BACKUP_ROOT="/backup/wordpress-snap"|' /root/wp-deploy-snap.conf
sudo wordpress-auto-backup --config /root/wp-deploy-snap.conf --no-upload
```

### Single-site ad-hoc backup

Doesn't require config — just a path:

```bash
sudo wordpress-auto-backup --site /var/www/blog.example.com --no-upload
```

This still respects the global `BACKUP_ROOT`, `FILES_SCOPE`, etc. from `backup.conf` (config is still loaded — only the site list is overridden).

### Backup just before a WP core / plugin update

```bash
sudo wordpress-auto-backup --site /var/www/blog.example.com --no-upload && \
  sudo /opt/wordpress-auto-backup/scripts/verify.sh \
    "/backup/wordpress/$(ls -1 /backup/wordpress | tail -1)" && \
  sudo -u www-data wp --path=/var/www/blog.example.com plugin update --all
```

## Environment variables

Most options live in `backup.conf`, but a few are accepted as env vars for one-offs:

| Var | Effect |
|---|---|
| `DRY_RUN=1` | Same as `--dry-run` |
| `VERBOSE=1` | Same as `--verbose` |
| `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` / `AWS_DEFAULT_REGION` | Consumed by the S3 remote driver |
| `MYSQL_PWD` | NOT set manually — the tool sets it internally from `wp-config.php` |

## Progress & monitoring

Each phase prints a banner to stdout and the log:

```
==============================================================================
PHASE 3/5  Backing up each site
==============================================================================
---- site1.example.com  (/var/www/site1.example.com) ----
2026-04-17 02:45:03 [INFO]    dumping DB (wp-cli) for site1.example.com
2026-04-17 02:45:08 [INFO]      db: 28M  /backup/wordpress/.../site1.example.com/db.sql.gz
2026-04-17 02:45:08 [INFO]    archiving files (webroot scope) for site1.example.com
2026-04-17 02:47:33 [INFO]      files: 1.2G  /backup/wordpress/.../site1.example.com/files.tar.gz
```

Watch live:

```bash
sudo tail -f /var/log/wordpress-auto-backup/backup-*.log
```

## Interpreting the output

- **`[INFO]`** — normal progress.
- **`[WARN]`** — unusual but non-fatal. Example: a single site failed but others succeeded.
- **`[ERROR]`** — hard failure; script aborts. Preceding lines show the real cause.
- **`[DRY-RUN] <cmd>`** — appears only with `--dry-run`.

Green "WordPress Auto Backup Complete" banner = success. Everything else = open the log.
