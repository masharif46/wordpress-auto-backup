# Remote storage

Detailed setup for each of the three upload drivers.

## Contents

- [Choosing a driver](#choosing-a-driver)
- [rsync over SSH](#rsync-over-ssh)
- [S3 / S3-compatible](#s3--s3-compatible)
- [SFTP](#sftp)
- [Two-site replication](#two-site-replication)
- [Bandwidth throttling](#bandwidth-throttling)
- [Testing a target](#testing-a-target)

## Choosing a driver

| Driver | Pick it if… |
|---|---|
| `rsync` | You have a dedicated backup box / NAS with SSH access. Simplest and most restartable. |
| `s3` | You want cloud durability, lifecycle policies, near-infinite scale. |
| `sftp` | Your only off-site option is an SFTP-only hosting account. |
| `none` | You're mirroring `${BACKUP_ROOT}` via block-level snapshots, ZFS send, etc. |

All drivers operate on the full timestamped directory after it's written locally — if upload fails, the local copy stays put and the next nightly tries again.

## rsync over SSH

### Config

```bash
REMOTE_DRIVER="rsync"
REMOTE_RSYNC_TARGET="backup@nas.example.com:/srv/backups/wordpress"
REMOTE_RSYNC_SSH_KEY="/root/.ssh/id_rsa"
# Optional:
REMOTE_RSYNC_OPTS="--bwlimit=20000"
```

### Set up SSH key

```bash
# On the WP server (once):
sudo ssh-keygen -t ed25519 -f /root/.ssh/wp-backup -N ''
sudo chmod 600 /root/.ssh/wp-backup

sudo ssh-copy-id -i /root/.ssh/wp-backup.pub backup@nas.example.com
sudo ssh -i /root/.ssh/wp-backup backup@nas.example.com 'echo ok'
```

Point `REMOTE_RSYNC_SSH_KEY` at `/root/.ssh/wp-backup`.

### Lock down the remote user

On the NAS / backup server, restrict the `backup` user to rsync-into-one-dir:

```bash
# /home/backup/.ssh/authorized_keys
command="rsync --server -vlogDtpre.iLsfxC . /srv/backups/wordpress/",no-agent-forwarding,no-port-forwarding,no-pty,no-user-rc,no-X11-forwarding ssh-ed25519 AAAA... wp-backup-key
```

## S3 / S3-compatible

### Install AWS CLI

```bash
# RHEL / AlmaLinux / Rocky:
sudo dnf install -y python3-pip
sudo pip3 install awscli

# Debian / Ubuntu:
sudo apt install -y awscli
```

### Credentials (preferred: out-of-config)

```ini
# /root/.aws/credentials  (chmod 600)
[default]
aws_access_key_id = AKIA...
aws_secret_access_key = ...
region = us-east-1
```

### Config

```bash
REMOTE_DRIVER="s3"
REMOTE_S3_BUCKET="my-wp-backups"
REMOTE_S3_PREFIX="wordpress/prod/web01"
REMOTE_S3_SC="STANDARD_IA"
# Non-AWS providers:
# REMOTE_S3_ENDPOINT="https://s3.us-west-1.wasabisys.com"
```

### IAM policy (AWS minimum)

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["s3:PutObject", "s3:GetObject", "s3:DeleteObject", "s3:AbortMultipartUpload"],
      "Resource": "arn:aws:s3:::my-wp-backups/wordpress/*"
    },
    {
      "Effect": "Allow",
      "Action": ["s3:ListBucket"],
      "Resource": "arn:aws:s3:::my-wp-backups"
    }
  ]
}
```

### Lifecycle rules

Add an S3 lifecycle on the `wordpress/` prefix to cut cost:

- Transition to `STANDARD_IA` after 0 days
- Transition to `GLACIER` after 30 days
- Expire after 365 days

AWS handles retention on the remote side — you can set `RETENTION_DAYS=7` locally without losing long-term backups.

### Provider endpoints

| Provider | `REMOTE_S3_ENDPOINT` |
|---|---|
| AWS | *(leave empty)* |
| Wasabi (us-west-1) | `https://s3.us-west-1.wasabisys.com` |
| Backblaze B2 S3 gateway | `https://s3.us-east-005.backblazeb2.com` |
| DigitalOcean Spaces | `https://nyc3.digitaloceanspaces.com` |
| Cloudflare R2 | `https://<accountid>.r2.cloudflarestorage.com` |
| MinIO (self-hosted) | `https://minio.internal:9000` |

## SFTP

```bash
sudo dnf install -y lftp     # or: apt install -y lftp
```

### Config — key auth (recommended)

```bash
REMOTE_DRIVER="sftp"
REMOTE_SFTP_HOST="backup.example.com"
REMOTE_SFTP_PORT=22
REMOTE_SFTP_USER="backup"
REMOTE_SFTP_SSH_KEY="/root/.ssh/id_rsa"
REMOTE_SFTP_PATH="/srv/backups/wordpress"
```

### Config — password auth

```bash
REMOTE_DRIVER="sftp"
REMOTE_SFTP_HOST="backup.example.com"
REMOTE_SFTP_USER="backup"
REMOTE_SFTP_PASS="replace-me"
REMOTE_SFTP_PATH="/srv/backups/wordpress"
```

Prefer keys. If you must use a password, `backup.conf` must be `chmod 600 root:root`.

## Two-site replication

Copy to two destinations by running the backup twice or syncing from the first target:

```cron
# 02:45 — primary (rsync)
45 2 * * * root /usr/local/sbin/wordpress-auto-backup

# 03:30 — mirror newest run to S3 (no re-backup)
30 3 * * * root aws s3 sync \
    "/backup/wordpress/$(ls -1 /backup/wordpress | tail -1)" \
    "s3://my-wp-backups/mirror/$(ls -1 /backup/wordpress | tail -1)" \
    --only-show-errors
```

## Bandwidth throttling

| Driver | Throttle |
|---|---|
| rsync | `REMOTE_RSYNC_OPTS="--bwlimit=20000"` (KB/s) |
| aws s3 | No native throttle. Use [trickle](https://github.com/mariusae/trickle) or shape the NIC. |
| lftp | `set net:limit-rate 20M` in `/root/.lftprc` |

## Testing a target

Before enabling nightlies, confirm the upload path works on a small run:

```bash
# Back up just one tiny site with --site, verify upload succeeds:
sudo wordpress-auto-backup --site /var/www/smallest-site
sudo tail -80 /var/log/wordpress-auto-backup/backup-*.log \
    | grep -E 'Upload|upload complete|upload failed'
```
