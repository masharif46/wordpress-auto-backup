# FAQ

## Contents

- [General](#general)
- [Scope & design](#scope--design)
- [Operations](#operations)
- [Security](#security)
- [Comparison to WP backup plugins](#comparison-to-wp-backup-plugins)

## General

### Does this need a WordPress plugin installed?

**No.** That's the whole point. Backups happen entirely outside PHP, at the OS level, as root (or any user with read access to the site). WordPress doesn't need to boot, let alone be healthy.

### Does it work on managed WordPress hosts (WP Engine, Kinsta, Cloudways)?

Only if you have SSH access and can install Bash scripts. Most fully managed hosts don't give that level of access, so no — they have their own backup story. Use this on your own servers, VPS, cPanel/Plesk boxes, or Docker hosts.

### Multisite (WPMU)?

Yes. The tool reads `wp-config.php`, detects `MULTISITE`, and when possible uses `wp db export` (via `wp-cli`) which knows about cross-network tables. With `USE_WP_CLI=no`, set `DB_DUMP_SCOPE=full` so multi-network tables aren't filtered out by the `table_prefix` scope.

### Multiple WP installs sharing one database?

Supported. Each site's `wp-config.php` has its own `table_prefix`, and the default `DB_DUMP_SCOPE=prefix` dumps only tables matching that prefix per-site. Each site gets its own `db.sql.gz`, scoped correctly.

### Can I back up ClassicPress / other WP forks?

Yes if the layout is identical (`wp-config.php`, `wp-content/`, same DB schema). Post an issue with the fork name if discovery breaks.

## Scope & design

### Why not just one giant `tar` of `/var/www` + one mysqldump of the whole DB?

For multi-tenant servers, per-site backups are enormously more useful than a single monolith:

- Restore one site without touching others.
- Track per-site size growth over time (manifest.tsv).
- Different retention / remote settings per site become trivial to add.
- A corrupt backup of one site doesn't taint the others.

### Why not Python / Go?

Same reasoning as `cpanel-auto-backup`: it's a system-admin tool that runs as root, wraps `tar` + `mysqldump` + `rsync` / `aws` / `lftp`, and lives ~1,500 lines. Bash is the lowest-friction install for that shape of work.

### Why not call `wp db export` everywhere?

`wp-cli` needs to boot WordPress (`require wp-config.php`, initialize plugins). If a plugin has a fatal error, `wp-cli` fails too. The tool prefers `wp-cli` when available but falls back to raw `mysqldump` so a broken plugin never blocks a backup.

## Operations

### How long does a run take?

Mostly depends on file count, not total bytes:

- **~100k files / 10 GB** → a few minutes.
- **1M files / 100 GB** (big WooCommerce uploads dir) → 30–60 min.

The DB dump is usually the fastest phase — MySQL dumps at ~100 MB/s on modern hardware.

### How much disk does one backup take?

Files tar + DB dump, after gzip:

- A typical blog: 50 MB – 500 MB.
- A mid-size WooCommerce shop: 2–10 GB.
- A big site with years of image uploads: 10–100 GB.

Plan `BACKUP_ROOT` for at least `N_retained * typical_run_size`.

### Does it lock the DB during dumps?

No — `mysqldump --single-transaction --quick --skip-lock-tables` takes a consistent InnoDB snapshot without blocking writers. The site stays online during the backup.

### Will it catch a file uploaded mid-run?

If the file appears after the archiver has already walked that directory, no. Upload activity during backup is rare, and the next nightly catches it. For strict atomicity, quiesce the site (maintenance mode) for the duration — `wp maintenance-mode activate && wordpress-auto-backup --site ... && wp maintenance-mode deactivate`.

### Can I back up in parallel across sites?

Yes — see [CRON.md Per-site cron for parallelism](CRON.md#per-site-cron-for-parallelism). Just stagger cron entries by 1–2 min to avoid simultaneous MySQL lock contention.

### How do I test a restore without touching production?

Spin up a throwaway VM / container with the same LAMP/LEMP stack, copy the backup dir, run `restore-site.sh` into it. Quarterly is a reasonable cadence.

## Security

### Who can read the backups?

By default, only root. `BACKUP_ROOT`, `LOG_DIR`, and `backup.conf` are all `0700` / `0600`.

### The backups contain `wp-config.php` — that has the DB password in plaintext?

Yes — that's unavoidable, since the tool needs it to restore. Treat the backup directory **as sensitive as the server itself**:

- Local: encrypted volume (LUKS / dm-crypt).
- Remote: SSE-S3 / SSE-KMS on the S3 bucket, or an encrypted filesystem on the rsync target.
- Never keep a world-readable copy.

### Can I encrypt backups at rest?

Not built-in. Options:

- **S3**: enable bucket-level encryption (transparent).
- **rsync target**: host the destination on a LUKS volume.
- **End-to-end**: wrap each artifact with `gpg --encrypt` before upload — requires code changes; PR welcome.

### What about attacker access to `backup.conf`?

`backup.conf` may hold SSH key paths, S3 keys, Slack webhooks. Keep it `chmod 600 root:root`. The tool warns at load time if perms are loose.

## Comparison to WP backup plugins

| Feature | wordpress-auto-backup | UpdraftPlus | All-in-One WP Migration | Duplicator |
|---|---|---|---|---|
| Runs outside PHP limits | ✅ | ❌ | ❌ | ❌ |
| Works when WP is broken | ✅ | ❌ | ❌ | ❌ |
| Multi-site (multiple WP installs on one server) | ✅ | per-install | per-install | per-install |
| Multisite (WPMU) support | ✅ | ✅ | ✅ (Unlimited) | ✅ |
| Incremental | ❌ | ✅ (paid) | ❌ | ❌ |
| S3 / cloud storage | ✅ | ✅ (paid) | ✅ (paid) | ✅ (paid) |
| SFTP / rsync | ✅ | ✅ (paid) | ❌ | ❌ |
| Client-side encryption | roadmap | ✅ (paid) | ❌ | ✅ (paid) |
| Free | ✅ | partial | partial | partial |
| Scriptable / git-versionable | ✅ | ❌ | ❌ | ❌ |
| Plugin-free (zero attack surface) | ✅ | ❌ | ❌ | ❌ |

Use a plugin when:

- You don't have SSH access (managed hosting).
- You want a one-click restore inside wp-admin.
- You need incremental / deduplicating backups and budget for a paid plugin.

Use this tool when:

- You administer the server.
- You have multiple WP installs on one host and want one rotation/retention policy for all of them.
- You want a plaintext, scriptable, auditable backup workflow.
