---
name: Bug report
about: Something isn't working
title: "bug: "
labels: bug
---

## Summary

One-sentence description of what's wrong.

## Environment

- `wordpress-auto-backup --version`:
- OS / distro:
- WordPress version (`wp --path=<site> core version`):
- PHP version (`php -v`):
- MySQL/MariaDB version (`mysql --version`):
- Invocation (cron / manual / flags used):

## What you did

Exact commands, in order:

```bash
sudo wordpress-auto-backup --dry-run
```

## What you expected

## What actually happened

## Relevant log excerpt

Last ~50 lines of `/var/log/wordpress-auto-backup/backup-<latest>.log`:

```
paste here
```

## Redacted backup.conf

Paste your `/etc/wordpress-auto-backup/backup.conf` with credentials removed
(anything starting with `REMOTE_*`, `AWS_*`, `*PASS*`, `WEBHOOK`):

```bash
```

## Representative wp-config.php (if a parsing bug)

Redact the DB password. We need the full `define(...)` lines for DB_NAME,
DB_USER, DB_HOST, the `$table_prefix` line, and any multi-line setup code
around them:

```php
```

## Anything else?
