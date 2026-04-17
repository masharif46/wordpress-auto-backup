# Restoring a WordPress backup

Three scenarios: **one full site**, **just the DB**, **just the files**. Every artifact is standard `.tar.gz` / `.sql.gz`, so you can also restore by hand without the helper.

## Contents

- [Before you start](#before-you-start)
- [Scenario 1: full site restore (helper)](#scenario-1-full-site-restore-helper)
- [Scenario 2: DB-only restore](#scenario-2-db-only-restore)
- [Scenario 3: files-only restore](#scenario-3-files-only-restore)
- [Restore to a new server / new domain](#restore-to-a-new-server--new-domain)
- [Restore by hand (no helper)](#restore-by-hand-no-helper)
- [Verifying the restore](#verifying-the-restore)
- [Rollback](#rollback)

## Before you start

1. **Pick the correct backup run:**
   ```bash
   ls -1tr /backup/wordpress
   # 2026-04-15_024500
   # 2026-04-16_024500
   # 2026-04-17_024500    ← most recent
   ```
2. **Verify it:**
   ```bash
   sudo /opt/wordpress-auto-backup/scripts/verify.sh /backup/wordpress/2026-04-17_024500
   ```
   All `[ OK ]`? Proceed. Any `[FAIL]`? Pick the previous run.
3. **Snapshot current state first:**
   ```bash
   sudo wordpress-auto-backup --site /var/www/blog.example.com --no-upload
   ```

## Scenario 1: full site restore (helper)

```bash
sudo /opt/wordpress-auto-backup/scripts/restore-site.sh \
    --backup /backup/wordpress/2026-04-17_024500/blog.example.com \
    --target /var/www/blog.example.com
```

What the helper does:

1. Renames the existing target to `/var/www/blog.example.com.pre-restore-YYYYMMDD-HHMMSS/` (skip with `--keep-existing`).
2. Extracts the files archive into the target.
3. Parses the restored `wp-config.php` for `DB_NAME`, `DB_USER`, `DB_PASSWORD`, `DB_HOST`.
4. `CREATE DATABASE IF NOT EXISTS` + `mysql < db.sql.gz`.
5. `chown -R` the tree to match the original `wp-config.php` owner (override with `--owner`).

## Scenario 2: DB-only restore

If the site files are fine but the DB is corrupted / needs rollback:

```bash
sudo /opt/wordpress-auto-backup/scripts/restore-site.sh \
    --backup /backup/wordpress/2026-04-17_024500/blog.example.com \
    --target /var/www/blog.example.com \
    --db-only \
    --keep-existing
```

`--keep-existing` is important here — without it, the helper would rename the live site directory.

Or by hand:

```bash
cd /var/www/blog.example.com
DB_NAME=$(sed -nE "s/.*DB_NAME.*'([^']+)'.*/\1/p"     wp-config.php | head -1)
DB_USER=$(sed -nE "s/.*DB_USER.*'([^']+)'.*/\1/p"     wp-config.php | head -1)
DB_PASS=$(sed -nE "s/.*DB_PASSWORD.*'([^']+)'.*/\1/p" wp-config.php | head -1)

gunzip -c /backup/wordpress/2026-04-17_024500/blog.example.com/db.sql.gz \
    | mysql -u "${DB_USER}" -p"${DB_PASS}" "${DB_NAME}"
```

## Scenario 3: files-only restore

If the DB is fine but files got deleted / defaced / ransomwared:

```bash
sudo /opt/wordpress-auto-backup/scripts/restore-site.sh \
    --backup /backup/wordpress/2026-04-17_024500/blog.example.com \
    --target /var/www/blog.example.com \
    --files-only
```

## Restore to a new server / new domain

When moving a WordPress site between servers or changing the primary domain:

1. Do the helper restore into the new location:
   ```bash
   sudo /opt/wordpress-auto-backup/scripts/restore-site.sh \
       --backup /backup/wordpress/2026-04-17_024500/blog.example.com \
       --target /var/www/new.example.com \
       --owner www-data:www-data
   ```
2. **Update `wp-config.php`** for the new DB host/creds if they changed.
3. **Update WordPress site URL** (critical — WordPress hardcodes the old domain in many tables):
   ```bash
   cd /var/www/new.example.com
   sudo -u www-data wp option update home 'https://new.example.com'
   sudo -u www-data wp option update siteurl 'https://new.example.com'
   sudo -u www-data wp search-replace 'https://old.example.com' 'https://new.example.com' --all-tables
   ```
4. Flush any caches:
   ```bash
   sudo -u www-data wp cache flush
   sudo -u www-data wp rewrite flush
   ```
5. If you don't have wp-cli, the same search-replace can be done in a SQL client — but wp-cli is essential here because serialized PHP strings (widgets, theme options) have length prefixes that break if you naively `sed` them.

## Restore by hand (no helper)

The backup directory layout:

```
/backup/wordpress/2026-04-17_024500/blog.example.com/
├── db.sql.gz          # mysqldump output, gzipped
└── files.tar.gz       # tar.gz of the site
```

Manual steps:

```bash
# 1. Extract files.
mkdir -p /var/www/blog.example.com
cd /var/www/blog.example.com
tar -xzf /backup/wordpress/2026-04-17_024500/blog.example.com/files.tar.gz \
    --strip-components=1                    # if webroot scope
# (for content/minimal scope, drop --strip-components)

# 2. Ownership.
chown -R www-data:www-data /var/www/blog.example.com

# 3. DB.
cd /var/www/blog.example.com
DB_NAME=$(grep DB_NAME     wp-config.php | grep -oE "'[^']+'" | sed -n '2p' | tr -d "'")
DB_USER=$(grep DB_USER     wp-config.php | grep -oE "'[^']+'" | sed -n '2p' | tr -d "'")
DB_PASS=$(grep DB_PASSWORD wp-config.php | grep -oE "'[^']+'" | sed -n '2p' | tr -d "'")

mysql -u"${DB_USER}" -p"${DB_PASS}" \
    -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\`"
gunzip -c /backup/wordpress/2026-04-17_024500/blog.example.com/db.sql.gz \
    | mysql -u"${DB_USER}" -p"${DB_PASS}" "${DB_NAME}"
```

## Verifying the restore

```bash
# HTTP check.
curl -I https://blog.example.com

# WP thinks it's healthy?
sudo -u www-data wp --path=/var/www/blog.example.com core is-installed && echo OK

# Compare post counts against the backup as a sanity check.
sudo -u www-data wp --path=/var/www/blog.example.com post list --post_type=post --format=count

# Filesystem integrity.
find /var/www/blog.example.com/wp-content/uploads -type f | wc -l
```

## Rollback

The helper stashes the pre-restore tree at `${TARGET}.pre-restore-<timestamp>/`. To roll back:

```bash
cd /var/www
sudo rm -rf blog.example.com
sudo mv blog.example.com.pre-restore-20260417-103045 blog.example.com
# Re-restore the DB from the pre-restore snapshot you took at the start:
sudo /opt/wordpress-auto-backup/scripts/restore-site.sh \
    --backup /backup/wordpress/<pre-restore-snapshot>/blog.example.com \
    --target /var/www/blog.example.com \
    --db-only --keep-existing
```
