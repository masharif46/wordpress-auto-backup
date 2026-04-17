#!/usr/bin/env bash
#
# scripts/restore-site.sh — restore one WordPress site from a backup directory.
#
# Given a per-site backup folder (containing db.sql.gz + files.tar.gz),
# this script:
#   1. Optionally renames the existing site directory to <dir>.pre-restore.
#   2. Extracts the file archive into the target dir.
#   3. Restores the DB dump into the DB named in the extracted wp-config.php.
#   4. Fixes ownership to match the original web-server user.
#
# Usage:
#   sudo ./scripts/restore-site.sh \
#         --backup /backup/wordpress/2026-04-17_024500/blog.example.com \
#         --target /var/www/blog.example.com
#
#   Optional:
#     --keep-existing      Do NOT rename the existing target; overwrite instead.
#     --owner user:group   chown the restored tree (default: same as wp-config.php).
#     --db-only            Only restore the DB; skip file extraction.
#     --files-only         Only extract files; skip DB restore.

set -Eeuo pipefail

BACKUP=""
TARGET=""
KEEP_EXISTING=0
DB_ONLY=0
FILES_ONLY=0
OWNER_OVERRIDE=""

usage() {
    sed -n '3,24p' "$0" | sed 's/^# //; s/^#//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --backup)        BACKUP="$2"; shift 2 ;;
        --target)        TARGET="$2"; shift 2 ;;
        --keep-existing) KEEP_EXISTING=1; shift ;;
        --owner)         OWNER_OVERRIDE="$2"; shift 2 ;;
        --db-only)       DB_ONLY=1; shift ;;
        --files-only)    FILES_ONLY=1; shift ;;
        --help|-h)       usage; exit 0 ;;
        *)               echo "Unknown arg: $1" >&2; usage; exit 64 ;;
    esac
done

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    echo "Must be run as root." >&2
    exit 2
fi
if [[ -z "${BACKUP}" || -z "${TARGET}" ]]; then
    usage; exit 64
fi
if [[ ! -d "${BACKUP}" ]]; then
    echo "Backup directory not found: ${BACKUP}" >&2
    exit 1
fi

FILES_TGZ="${BACKUP}/files.tar.gz"
DB_GZ="${BACKUP}/db.sql.gz"

if [[ ${DB_ONLY} -ne 1 && ! -f "${FILES_TGZ}" ]]; then
    echo "Missing files.tar.gz in ${BACKUP}" >&2
    exit 1
fi
if [[ ${FILES_ONLY} -ne 1 && ! -f "${DB_GZ}" ]]; then
    echo "Missing db.sql.gz in ${BACKUP}" >&2
    exit 1
fi

echo "==> Restoring site"
echo "    backup : ${BACKUP}"
echo "    target : ${TARGET}"

# -----------------------------------------------------------------------------
# 1. Files
# -----------------------------------------------------------------------------
if [[ ${DB_ONLY} -ne 1 ]]; then
    if [[ -d "${TARGET}" && ${KEEP_EXISTING} -ne 1 ]]; then
        ts=$(date +%Y%m%d-%H%M%S)
        echo "==> Renaming existing target to ${TARGET}.pre-restore-${ts}"
        mv "${TARGET}" "${TARGET}.pre-restore-${ts}"
    fi
    mkdir -p "${TARGET}"
    echo "==> Extracting ${FILES_TGZ} into ${TARGET}"
    # The archive may have either the site dir as its root entry (webroot
    # scope) or wp-content/wp-config.php at top (content scope). Handle both
    # by peeking at the first entry.
    first=$(tar -tzf "${FILES_TGZ}" | head -1)
    if [[ "${first}" == wp-content/* || "${first}" == wp-config.php* || "${first}" == .htaccess* ]]; then
        # content/minimal scope — extract directly into TARGET.
        tar -xzf "${FILES_TGZ}" -C "${TARGET}"
    else
        # webroot scope — first entry is the site dir; strip one leading
        # component so its contents land inside TARGET.
        tar -xzf "${FILES_TGZ}" -C "${TARGET}" --strip-components=1
    fi
fi

# -----------------------------------------------------------------------------
# 2. Database
# -----------------------------------------------------------------------------
if [[ ${FILES_ONLY} -ne 1 ]]; then
    WP_CONFIG="${TARGET}/wp-config.php"
    if [[ ! -f "${WP_CONFIG}" ]]; then
        echo "==> wp-config.php not found at ${WP_CONFIG}" >&2
        echo "    Cannot auto-detect DB credentials. Extract files first, or restore" >&2
        echo "    the DB manually:  gunzip -c ${DB_GZ} | mysql -u USER -p DB" >&2
        exit 1
    fi
    DB_NAME=$(sed -nE "s/^[[:space:]]*define\([[:space:]]*['\"]DB_NAME['\"][[:space:]]*,[[:space:]]*['\"]([^'\"]*)['\"].*/\1/p"     "${WP_CONFIG}" | head -1)
    DB_USER=$(sed -nE "s/^[[:space:]]*define\([[:space:]]*['\"]DB_USER['\"][[:space:]]*,[[:space:]]*['\"]([^'\"]*)['\"].*/\1/p"     "${WP_CONFIG}" | head -1)
    DB_PASS=$(sed -nE "s/^[[:space:]]*define\([[:space:]]*['\"]DB_PASSWORD['\"][[:space:]]*,[[:space:]]*['\"]([^'\"]*)['\"].*/\1/p" "${WP_CONFIG}" | head -1)
    DB_HOST=$(sed -nE "s/^[[:space:]]*define\([[:space:]]*['\"]DB_HOST['\"][[:space:]]*,[[:space:]]*['\"]([^'\"]*)['\"].*/\1/p"     "${WP_CONFIG}" | head -1)
    DB_HOST="${DB_HOST:-localhost}"

    if [[ -z "${DB_NAME}" || -z "${DB_USER}" ]]; then
        echo "==> Could not parse DB credentials from ${WP_CONFIG}" >&2
        exit 1
    fi

    echo "==> Restoring DB ${DB_NAME} as ${DB_USER}@${DB_HOST}"
    mysql -u "${DB_USER}" -p"${DB_PASS}" -h "${DB_HOST%%:*}" -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\`"
    gunzip -c "${DB_GZ}" | mysql -u "${DB_USER}" -p"${DB_PASS}" -h "${DB_HOST%%:*}" "${DB_NAME}"
fi

# -----------------------------------------------------------------------------
# 3. Fix ownership
# -----------------------------------------------------------------------------
if [[ -d "${TARGET}" ]]; then
    if [[ -n "${OWNER_OVERRIDE}" ]]; then
        echo "==> chown -R ${OWNER_OVERRIDE} ${TARGET}"
        chown -R "${OWNER_OVERRIDE}" "${TARGET}"
    else
        # Guess from wp-config.php ownership if the file survived the restore.
        if [[ -f "${TARGET}/wp-config.php" ]]; then
            owner=$(stat -c '%U:%G' "${TARGET}/wp-config.php")
            echo "==> chown -R ${owner} ${TARGET}  (from wp-config.php)"
            chown -R "${owner}" "${TARGET}"
        fi
    fi
fi

echo "==> Restore complete."
echo "    Visit the site and confirm it loads."
echo "    Pre-restore copy (if any): ${TARGET}.pre-restore-*"
