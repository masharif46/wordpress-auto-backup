# Security Policy

## Reporting a vulnerability

If you believe you've found a security issue in `wordpress-auto-backup` — for example:

- A way to trick the tool into reading or writing outside `BACKUP_ROOT`.
- A path that causes the tool to exfiltrate `wp-config.php` contents or DB credentials to an unintended destination.
- An injection vector in the config loader, the `wp-config.php` parser, the rsync/S3/SFTP wrappers, or the notification senders.
- Any scenario where a lower-privilege user could influence a root-level action the tool performs.

**Please do not open a public GitHub issue.** Email the maintainer privately:

- **masharif46** — via the email address listed on [github.com/masharif46](https://github.com/masharif46)

Include:

1. A clear description of the issue.
2. Smallest reproducer (commands, config snippet, sample `wp-config.php`).
3. The impact you believe it has.

Response target: 7 days for an acknowledgement and initial assessment. We'll coordinate disclosure and a patched release.

## Scope

**In scope:**

- All shell code in this repository.
- The installer script.
- How the tool handles configuration files, log files, backup directories, and `wp-config.php` parsing.

**Out of scope:**

- Vulnerabilities in WordPress itself (report to [WordPress Security](https://wordpress.org/news/category/security/)).
- Vulnerabilities in `mysqldump`, `rsync`, `aws` CLI, `lftp`, `tar`, `gzip`, `wp-cli`, or PHP (report upstream).
- Operator misconfiguration (weak SSH keys, world-readable `backup.conf`, unencrypted backup volumes).

## Supported versions

| Version | Supported |
|---|---|
| 1.x | ✅ |
| < 1.0 | ❌ (no prior releases) |

## Hardening recommendations for operators

1. **Run as root.** The tool needs to read every site's files and DB credentials. Downgrading to a lower-priv user just means granting that user similar powers.
2. **Chmod 600 / chown root:root** every credentials file — `backup.conf`, `~/.my.cnf`, `~/.aws/credentials`, SSH private keys.
3. **Lock down remote backup accounts**: SSH `command=` / `rrsync` / chroot for rsync+SFTP; scoped IAM policies for S3.
4. **Encrypt backups at rest.** LUKS on local volumes, SSE on S3 buckets, encrypted filesystems on remote rsync targets.
5. **Audit access** to `/backup/wordpress` — any reader of those files can lift every WordPress DB password on the server.
6. **Monitor** backup log sizes and exit codes. Silent zero-byte logs or consistent non-zero exits mean something's wrong.
7. **Test restores quarterly.** Untested backups aren't backups.
