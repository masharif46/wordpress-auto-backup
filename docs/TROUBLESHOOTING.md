# Troubleshooting

## Contents

- [General diagnostic steps](#general-diagnostic-steps)
- [Pre-flight / config](#pre-flight--config)
- [Discovery](#discovery)
- [Database phase](#database-phase)
- [Files phase](#files-phase)
- [Upload phase](#upload-phase)
- [Rotation phase](#rotation-phase)
- [Cron runs silently do nothing](#cron-runs-silently-do-nothing)
- [Notifications not firing](#notifications-not-firing)
- [Collecting a support bundle](#collecting-a-support-bundle)

## General diagnostic steps

```bash
# Version and config sanity:
sudo wordpress-auto-backup --version
sudo bash -n /etc/wordpress-auto-backup/backup.conf

# Dry-run: exercises every path without writing:
sudo wordpress-auto-backup --dry-run --verbose 2>&1 | tee /tmp/dry-run.log

# Newest real-run log:
sudo ls -1tr /var/log/wordpress-auto-backup/ | tail -1
```

## Pre-flight / config

### `Config file not found`

```bash
sudo cp /opt/wordpress-auto-backup/config/backup.conf.example /etc/wordpress-auto-backup/backup.conf
sudo chmod 600 /etc/wordpress-auto-backup/backup.conf
```

Or pass a custom path with `--config`.

### `Insufficient free space on /backup/wordpress`

Drop retention, move to a bigger volume, or delete old runs:

```bash
sudo rm -rf /backup/wordpress/2026-04-10_024500
```

### `Not running as root`

A warning, not a hard failure. Make sure the user running the tool can read every `wp-config.php` and the MySQL credentials work for its user. In practice root is simplest.

## Discovery

### `No WordPress installations found`

```bash
# Neither explicit nor autodiscover is matching anything. Try:
find /var/www /home -maxdepth 4 -name wp-config.php 2>/dev/null
```

Update `WP_SITES` or `WP_AUTODISCOVER_ROOTS` to match what you see.

### `Could not parse DB credentials from wp-config.php`

The regex fallback only handles the vanilla WordPress `wp-config.php` with single-line `define()` calls. Custom setups (Bedrock, Roots, multi-env configs) need PHP CLI installed:

```bash
sudo dnf install -y php-cli           # RHEL family
sudo apt install -y php-cli           # Debian family
```

Then re-run. The tool prefers PHP whenever it's available.

### Autodiscover missing a site

Check the depth:

```bash
AUTODISCOVER_MAX_DEPTH=6   # default is 4 — increase if sites live deep
```

## Database phase

### `mysqldump: Error: Access denied for user 'wpuser'@'localhost'`

The creds in `wp-config.php` actually don't work. Reproduce outside the tool:

```bash
cd /var/www/problem-site
DB_USER=$(sed -nE "s/.*DB_USER.*'([^']+)'.*/\1/p"     wp-config.php | head -1)
DB_PASS=$(sed -nE "s/.*DB_PASSWORD.*'([^']+)'.*/\1/p" wp-config.php | head -1)
DB_NAME=$(sed -nE "s/.*DB_NAME.*'([^']+)'.*/\1/p"     wp-config.php | head -1)
mysql -u"${DB_USER}" -p"${DB_PASS}" "${DB_NAME}" -e 'SELECT 1'
```

If that fails, the site's DB user was rotated or the credentials in `wp-config.php` are stale. Fix the site first.

### `mysqldump: Got error: 2002: No such file or directory`

`DB_HOST` points at a socket path the tool can't find. Set it correctly in `wp-config.php`:

```php
define('DB_HOST', '127.0.0.1');            // force TCP
// or, socket:
define('DB_HOST', 'localhost:/var/run/mysqld/mysqld.sock');
```

### Empty `db.sql.gz` removed

The dump produced zero bytes — usually because:

- `DB_DUMP_SCOPE=prefix` is set but the prefix in `wp-config.php` doesn't match any actual tables. Check:
  ```bash
  mysql -u"${DB_USER}" -p"${DB_PASS}" "${DB_NAME}" -e "SHOW TABLES LIKE '${PREFIX}%'"
  ```
- The DB exists but is empty. Not a bug — fix the site.

Workaround: set `DB_DUMP_SCOPE=full` in `backup.conf`.

### `wp-cli export failed … trying mysqldump`

`wp-cli` needs to boot the WordPress environment — if there's a fatal PHP error in a plugin, `wp` can't run. The tool falls back to `mysqldump` automatically. Fix the PHP error at leisure, or set `USE_WP_CLI=no` to skip `wp-cli` entirely.

## Files phase

### `tar: file changed as we read it`

A file was modified while being archived. tar still produced a valid archive, just with a warning. Common for `.log` files (already excluded by default) and session files. If noisy on a specific path, add to `FILES_EXTRA_EXCLUDES`.

### `tar: Cannot open: Permission denied`

The running user can't read something in the site tree. Either run as root, or `chmod` the problem path.

### Archive much bigger than expected

Likely a `wp-content/backups/` or `wp-content/ai1wm-backups/` directory (left by a previous plugin-based backup tool). Those are already in the default excludes — verify they're not in a non-standard path:

```bash
find /var/www/site -name 'backup-*' -o -name 'ai1wm-backups' -o -name 'updraft' 2>/dev/null
```

Add the discovered paths to `FILES_EXTRA_EXCLUDES`.

### Very slow archiving on big sites

`wp-content/uploads/` with millions of files will crawl. Options:

1. Use `FILES_SCOPE=minimal` and sync `uploads/` separately with rsync on a longer cadence.
2. Use `--bwlimit` (rsync driver) for the upload, not the archive step.
3. Switch to XFS/ext4 with `noatime` on `/var/www` if you haven't.

## Upload phase

### `rsync: ssh: Permission denied (publickey)`

```bash
sudo ssh -v -i /root/.ssh/id_rsa backup@nas.example.com 'true'
# Then look for "Offering public key" / "Authentication succeeded".
```

Fix with `ssh-copy-id`.

### `aws: command not found`

```bash
sudo dnf install -y python3-pip
sudo pip3 install awscli
```

### `aws s3 sync … An error occurred (AccessDenied)`

IAM key missing `s3:PutObject` on the prefix. See [REMOTE.md](REMOTE.md#iam-policy-aws-minimum) for the minimal policy.

### `lftp: Login failed`

Wrong creds or wrong key. Test outside the tool:

```bash
sudo lftp -u backup sftp://backup.example.com
```

## Rotation phase

### `Refusing to delete non-backup dir: /some/path`

Intentional safety guard — the candidate doesn't live under `BACKUP_ROOT` or doesn't match `YYYY-MM-DD_HHMMSS`. Investigate and remove by hand if safe.

### Retention keeps more than expected

Rotation keeps the **union** of daily + weekly + monthly rules. With `RETENTION_DAYS=7`, `WEEKLY=4`, `MONTHLY=12` you can easily have 15–20 kept. That's correct.

## Cron runs silently do nothing

```bash
sudo grep wordpress-auto-backup /var/log/cron | tail
```

If nothing is there:

```bash
cat /etc/cron.d/wordpress-auto-backup
sudo crontab -l -u root
```

Common causes:

- `PATH` missing `/usr/local/sbin` — use the shipped cron entry verbatim.
- Dangling symlink at `/usr/local/sbin/wordpress-auto-backup` after a rename/move.

## Notifications not firing

```bash
grep NOTIFY_ON /etc/wordpress-auto-backup/backup.conf
which mail sendmail curl
echo test | mail -s test you@example.com
```

For Slack / webhooks:

```bash
sudo tail -50 /var/log/wordpress-auto-backup/backup-*.log | grep -iE 'slack|webhook'
```

Re-run with `--verbose` to see the curl command.

## Collecting a support bundle

```bash
sudo tar czf /tmp/wordpress-auto-backup-debug.tar.gz \
    /etc/wordpress-auto-backup/backup.conf \
    /etc/cron.d/wordpress-auto-backup \
    /var/log/wordpress-auto-backup/backup-*.log \
    /opt/wordpress-auto-backup/CHANGELOG.md
```

**Redact credentials** (`REMOTE_*`, `AWS_SECRET_*`, webhook URLs, `REMOTE_SFTP_PASS`) before attaching. Sites' `wp-config.php` files are NOT in the bundle — the tool only logs paths, not contents.
