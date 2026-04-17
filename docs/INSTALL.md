# Install

## Contents

- [System layout](#system-layout)
- [Install via installer script](#install-via-installer-script)
- [Install via curl | bash](#install-via-curl--bash)
- [Install manually from a git clone](#install-manually-from-a-git-clone)
- [OS-specific prerequisites](#os-specific-prerequisites)
- [Verify the install](#verify-the-install)
- [Upgrade](#upgrade)
- [Uninstall](#uninstall)

## System layout

| Path | Purpose | Perms |
|---|---|---|
| `/opt/wordpress-auto-backup/` | Script tree | `0755` |
| `/usr/local/sbin/wordpress-auto-backup` | Symlink to `backup-wordpress.sh` | symlink |
| `/etc/wordpress-auto-backup/backup.conf` | Configuration | `0600` |
| `/var/log/wordpress-auto-backup/` | Per-run logs | `0700` |
| `/etc/cron.d/wordpress-auto-backup` | Optional nightly cron | `0644` |
| `${BACKUP_ROOT}` (e.g. `/backup/wordpress`) | Where backups land | `0700` |

## Install via installer script

```bash
git clone https://github.com/masharif46/wordpress-auto-backup.git
cd wordpress-auto-backup
sudo ./scripts/install.sh            # prompts about cron
sudo ./scripts/install.sh --cron     # install cron, no prompt
sudo ./scripts/install.sh --no-cron  # never install cron
```

## Install via curl | bash

```bash
curl -fsSL https://raw.githubusercontent.com/masharif46/wordpress-auto-backup/main/scripts/install.sh \
  | sudo bash -s -- --cron
```

Needs `git`, `bash`, `tar`, `gzip`, `mysqldump` on the host.

## Install manually from a git clone

```bash
sudo mkdir -p /opt/wordpress-auto-backup /etc/wordpress-auto-backup /var/log/wordpress-auto-backup
sudo chmod 700 /etc/wordpress-auto-backup /var/log/wordpress-auto-backup

sudo git clone https://github.com/masharif46/wordpress-auto-backup.git /opt/wordpress-auto-backup
sudo chmod +x /opt/wordpress-auto-backup/backup-wordpress.sh \
             /opt/wordpress-auto-backup/scripts/*.sh

sudo ln -s /opt/wordpress-auto-backup/backup-wordpress.sh \
           /usr/local/sbin/wordpress-auto-backup

sudo cp /opt/wordpress-auto-backup/config/backup.conf.example \
       /etc/wordpress-auto-backup/backup.conf
sudo chmod 600 /etc/wordpress-auto-backup/backup.conf
```

Optional cron:

```bash
sudo tee /etc/cron.d/wordpress-auto-backup >/dev/null <<'EOF'
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
45 2 * * * root /usr/local/sbin/wordpress-auto-backup --config /etc/wordpress-auto-backup/backup.conf >/dev/null 2>&1
EOF
```

## OS-specific prerequisites

### AlmaLinux / RHEL / Rocky (dnf)

```bash
sudo dnf install -y tar gzip mysql rsync php-cli
# Optional extras:
sudo dnf install -y lftp                                  # SFTP driver
sudo pip3 install awscli                                  # S3 driver
curl -O https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar
sudo mv wp-cli.phar /usr/local/bin/wp && sudo chmod +x /usr/local/bin/wp
```

### Ubuntu / Debian (apt)

```bash
sudo apt install -y tar gzip mysql-client rsync php-cli
sudo apt install -y lftp
sudo apt install -y awscli
curl -O https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar
sudo install wp-cli.phar /usr/local/bin/wp
```

### Arch

```bash
sudo pacman -S tar gzip mariadb-clients rsync php
sudo pacman -S lftp
pip install --user awscli
```

`php-cli` is optional but strongly recommended — the regex fallback parser for `wp-config.php` only handles the default single-line `define()` format.

## Verify the install

```bash
sudo wordpress-auto-backup --version
sudo wordpress-auto-backup --dry-run --verbose
cat /etc/cron.d/wordpress-auto-backup
```

A clean dry-run ends with the green "WordPress Auto Backup Complete" banner — no `[ERROR]` lines.

## Upgrade

```bash
cd /opt/wordpress-auto-backup
sudo git pull --ff-only

# Diff the template vs your live config to pick up new options:
diff -u /etc/wordpress-auto-backup/backup.conf \
        /opt/wordpress-auto-backup/config/backup.conf.example
```

See [CHANGELOG.md](../CHANGELOG.md) for breaking changes.

## Uninstall

```bash
sudo rm -f /etc/cron.d/wordpress-auto-backup
sudo rm -rf /opt/wordpress-auto-backup
sudo rm -f  /usr/local/sbin/wordpress-auto-backup
sudo rm -rf /var/log/wordpress-auto-backup
sudo rm -rf /etc/wordpress-auto-backup          # contains creds
# Actual backups — only delete if you're sure:
sudo rm -rf /backup/wordpress
```
