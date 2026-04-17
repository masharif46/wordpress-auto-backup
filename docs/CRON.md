# Scheduling

Patterns for running wordpress-auto-backup from cron.

## Contents

- [Default: nightly 02:45](#default-nightly-0245)
- [Custom times](#custom-times)
- [Twice daily: DB hourly, full overnight](#twice-daily-db-hourly-full-overnight)
- [Off-peak only](#off-peak-only)
- [Skip-if-already-running](#skip-if-already-running)
- [Load-aware scheduling](#load-aware-scheduling)
- [Per-site cron for parallelism](#per-site-cron-for-parallelism)
- [Disabling the nightly](#disabling-the-nightly)
- [Systemd timers instead of cron](#systemd-timers-instead-of-cron)

## Default: nightly 02:45

```bash
# /etc/cron.d/wordpress-auto-backup
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
45 2 * * * root /usr/local/sbin/wordpress-auto-backup --config /etc/wordpress-auto-backup/backup.conf >/dev/null 2>&1
```

Why `PATH` is set explicitly: cron's default `PATH=/usr/bin:/bin` omits `/usr/local/sbin` (where the symlink lives) and `/usr/local/bin` (common wp-cli install path).

## Custom times

```cron
# Every night at 03:30
30 3 * * * root /usr/local/sbin/wordpress-auto-backup

# Weekdays only, 04:00
0 4 * * 1-5 root /usr/local/sbin/wordpress-auto-backup

# Sundays at 01:00 (weekly-only policy)
0 1 * * 0 root /usr/local/sbin/wordpress-auto-backup
```

## Twice daily: DB hourly, full overnight

WordPress databases change more often than files do. Consider:

```cron
# DB-only every 6 hours — small, fast, non-blocking.
0  */6 * * * root /usr/local/sbin/wordpress-auto-backup --db-only --no-upload

# Full (DB + files + upload) at 02:45.
45 2   * * * root /usr/local/sbin/wordpress-auto-backup
```

Both runs share `BACKUP_ROOT` — each gets its own timestamped directory.

## Off-peak only

WordPress traffic typically peaks during the local business day. Schedule for the site's audience timezone, not the server's:

```cron
# Server in UTC, site serves North America (peak ~19:00 UTC)
# Run at 09:00 UTC = 05:00 Eastern, 02:00 Pacific — quiet everywhere.
0 9 * * * root /usr/local/sbin/wordpress-auto-backup
```

## Skip-if-already-running

The tool does not take its own lock. Wrap with `flock` to prevent overlapping runs on large installations:

```cron
45 2 * * * root /usr/bin/flock -n /var/run/wordpress-auto-backup.lock \
    /usr/local/sbin/wordpress-auto-backup >/dev/null 2>&1
```

`-n` means non-blocking — a second invocation while the first is still running exits immediately.

## Load-aware scheduling

Make the backup yield to production traffic:

```cron
45 2 * * * root /usr/bin/nice -n 19 /usr/bin/ionice -c3 \
    /usr/local/sbin/wordpress-auto-backup >/dev/null 2>&1
```

- `nice -n 19` — lowest CPU priority.
- `ionice -c3` — idle-class disk scheduling.

Takes ~2× longer but won't impact page response times.

## Per-site cron for parallelism

Large multi-site hosts may want sites backed up in parallel. Use `--site` in separate cron entries:

```cron
# Stagger starts 2 minutes apart to avoid simultaneous MySQL lock contention.
45 2 * * * root /usr/local/sbin/wordpress-auto-backup --site /var/www/a.example.com
47 2 * * * root /usr/local/sbin/wordpress-auto-backup --site /var/www/b.example.com
49 2 * * * root /usr/local/sbin/wordpress-auto-backup --site /var/www/c.example.com
```

Downside: each run creates its own timestamped directory, so rotation counts each as a separate "daily". Adjust `RETENTION_DAYS` accordingly (e.g. `RETENTION_DAYS=21` for 3 sites × 7 days).

Better approach for parallelism: run serially but mount `BACKUP_ROOT` on fast storage; `tar` + `mysqldump` on NVMe saturates most networks before CPU.

## Disabling the nightly

```bash
sudo rm /etc/cron.d/wordpress-auto-backup
```

Or comment out the line. Cron picks up changes immediately.

## Systemd timers instead of cron

```ini
# /etc/systemd/system/wordpress-auto-backup.service
[Unit]
Description=WordPress Auto Backup
Wants=network-online.target
After=network-online.target mariadb.service

[Service]
Type=oneshot
Nice=19
IOSchedulingClass=idle
ExecStart=/usr/local/sbin/wordpress-auto-backup --config /etc/wordpress-auto-backup/backup.conf
```

```ini
# /etc/systemd/system/wordpress-auto-backup.timer
[Unit]
Description=WordPress Auto Backup — nightly

[Timer]
OnCalendar=*-*-* 02:45:00
Persistent=true
RandomizedDelaySec=5m

[Install]
WantedBy=timers.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now wordpress-auto-backup.timer
sudo systemctl list-timers wordpress-auto-backup.timer
sudo rm /etc/cron.d/wordpress-auto-backup     # if switching from cron
```
