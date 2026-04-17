#!/usr/bin/env bash
# Several globals defined in this file (colour codes, CLI flags,
# retention defaults) are consumed by sourced library files under
# lib/. ShellCheck can't follow the dynamic `source "${LIB_DIR}/…"`
# loop at lint time, so it flags those as SC2034 "unused". Silencing
# at file level.
# shellcheck disable=SC2034
#
# WordPress Auto Backup
# =====================
# Server-side, plugin-free WordPress backups for any Linux host. Parses
# wp-config.php directly (or uses wp-cli if installed), dumps the DB,
# archives the files, rotates, and optionally uploads off-site.
#
# Repository : https://github.com/masharif46/wordpress-auto-backup
# Author     : masharif46 <https://github.com/masharif46>
# License    : MIT
# Version    : 1.0.0
#
# Usage:
#   sudo ./backup-wordpress.sh                         # full run, default config
#   sudo ./backup-wordpress.sh --dry-run               # show what would happen
#   sudo ./backup-wordpress.sh --db-only               # dump databases only
#   sudo ./backup-wordpress.sh --files-only            # archive files only
#   sudo ./backup-wordpress.sh --site /var/www/one     # backup one site, ad-hoc
#   sudo ./backup-wordpress.sh --no-upload             # skip remote upload
#
# ==============================================================================
set -Eeuo pipefail
IFS=$'\n\t'

# ------------------------------------------------------------------------------
# Globals
# ------------------------------------------------------------------------------
SCRIPT_VERSION="1.0.0"
SCRIPT_NAME="$(basename "$0")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="${SCRIPT_DIR}/lib"

LOG_DIR="/var/log/wordpress-auto-backup"
LOG_FILE="${LOG_DIR}/backup-$(date +%Y%m%d-%H%M%S).log"

DEFAULT_CONFIG="/etc/wordpress-auto-backup/backup.conf"
CONFIG_FILE="${DEFAULT_CONFIG}"

# Defaults (backup.conf can override these)
BACKUP_ROOT="/backup/wordpress"
RETENTION_DAYS=7
RETENTION_WEEKLY=0
RETENTION_MONTHLY=0

declare -a WP_SITES=()
declare -a WP_AUTODISCOVER_ROOTS=()

FILES_SCOPE="webroot"        # webroot | content | minimal
DB_DUMP_SCOPE="prefix"       # prefix | full
USE_WP_CLI="auto"            # auto | yes | no

# CLI flags
DRY_RUN=0
FORCE=0
MODE="all"                   # all | db | files
NO_UPLOAD=0
VERBOSE=0
ONE_SITE=""

START_TS=0

# ------------------------------------------------------------------------------
# Colours
# ------------------------------------------------------------------------------
if [[ -t 1 ]]; then
    C_RED=$'\033[0;31m'
    C_GREEN=$'\033[0;32m'
    C_YELLOW=$'\033[1;33m'
    C_BLUE=$'\033[0;34m'
    C_CYAN=$'\033[0;36m'
    C_BOLD=$'\033[1m'
    C_RESET=$'\033[0m'
else
    C_RED="" C_GREEN="" C_YELLOW="" C_BLUE="" C_CYAN="" C_BOLD="" C_RESET=""
fi

# ------------------------------------------------------------------------------
# Source library modules
# ------------------------------------------------------------------------------
for lib in common discovery database files rotation remote notify; do
    if [[ -f "${LIB_DIR}/${lib}.sh" ]]; then
        # shellcheck disable=SC1090
        source "${LIB_DIR}/${lib}.sh"
    else
        echo "ERROR: Missing required library: ${LIB_DIR}/${lib}.sh" >&2
        exit 1
    fi
done

# ------------------------------------------------------------------------------
# Usage
# ------------------------------------------------------------------------------
print_usage() {
    cat <<EOF
${SCRIPT_NAME} v${SCRIPT_VERSION}

Server-side, plugin-free WordPress backups. For each discovered WordPress
installation, dumps the database and archives the filesystem, then
optionally uploads off-site.

USAGE
    sudo ${SCRIPT_NAME} [OPTIONS]

OPTIONS
    --config FILE     Path to backup.conf (default: ${DEFAULT_CONFIG})
    --site PATH       Back up exactly one WP install at PATH (ignores config list)
    --dry-run         Show what would happen, change nothing on disk
    --force           Proceed past non-critical pre-flight failures
    --db-only         Dump databases only (skip file archives)
    --files-only      Archive files only (skip DB dumps)
    --no-upload       Skip the remote upload step
    --verbose, -v     Enable debug-level logging
    --version         Print version and exit
    --help, -h        Print help and exit

EXAMPLES
    # Nightly cron (default /etc/cron.d/wordpress-auto-backup):
    sudo ${SCRIPT_NAME}

    # Test config end-to-end without writing anything:
    sudo ${SCRIPT_NAME} --dry-run --verbose

    # One-off backup of a single site:
    sudo ${SCRIPT_NAME} --site /var/www/blog.example.com --no-upload

See docs/USAGE.md for the full guide.
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --config)      CONFIG_FILE="$2"; shift 2 ;;
            --site)        ONE_SITE="$2"; shift 2 ;;
            --dry-run)     DRY_RUN=1; shift ;;
            --force)       FORCE=1; shift ;;
            --db-only)     MODE="db"; shift ;;
            --files-only)  MODE="files"; shift ;;
            --no-upload)   NO_UPLOAD=1; shift ;;
            --verbose|-v)  VERBOSE=1; shift ;;
            --version)     echo "${SCRIPT_NAME} ${SCRIPT_VERSION}"; exit 0 ;;
            --help|-h)     print_usage; exit 0 ;;
            *)             echo "Unknown option: $1" >&2; print_usage; exit 64 ;;
        esac
    done
}

# ------------------------------------------------------------------------------
# Phases
# ------------------------------------------------------------------------------
phase_preflight() {
    log_phase "PHASE 1/5  Pre-flight checks"
    require_root_or_warn
    require_tool tar
    require_tool gzip
    require_tool mysqldump

    load_config "${CONFIG_FILE}"

    if [[ -n "${ONE_SITE}" ]]; then
        # Override the config's site list with a single ad-hoc site.
        WP_SITES=("${ONE_SITE}")
        WP_AUTODISCOVER_ROOTS=()
        log_info "Single-site mode: ${ONE_SITE}"
    fi

    BACKUP_DIR="${BACKUP_ROOT}/$(date +%Y-%m-%d_%H%M%S)"
    log_info "Backup dir will be: ${BACKUP_DIR}"

    ensure_backup_dir
    check_free_space "${BACKUP_ROOT}" 512
}

phase_discover() {
    log_phase "PHASE 2/5  Discovering WordPress installations"
    local -a sites=()
    mapfile -t sites < <(discover_sites) || exit 1
    if [[ ${#sites[@]} -eq 0 ]]; then
        log_error "No WordPress installations to back up."
        exit 1
    fi
    log_info "Found ${#sites[@]} site(s):"
    local s
    for s in "${sites[@]}"; do
        log_info "  ${s}"
    done
    # Export for later phases via a tmp file (associative arrays don't survive
    # function scope nicely when we want to iterate again).
    printf '%s\n' "${sites[@]}" > "${BACKUP_DIR}/.sites"
}

phase_backup_sites() {
    log_phase "PHASE 3/5  Backing up each site"
    local -a sites=()
    mapfile -t sites < "${BACKUP_DIR}/.sites"

    local ok=0 fail=0 s slug
    for s in "${sites[@]}"; do
        slug=$(site_slug "${s}")
        log_site_phase "${slug}  (${s})"

        if ! wp_parse_config "${s}"; then
            log_warn "Skipping ${slug}: wp-config.php unreadable"
            fail=$((fail+1))
            continue
        fi

        local this_ok=1

        if [[ "${MODE}" != "files" ]]; then
            if ! backup_site_database "${s}"; then
                this_ok=0
            fi
        fi
        if [[ "${MODE}" != "db" ]]; then
            if ! backup_site_files "${s}"; then
                this_ok=0
            fi
        fi

        if [[ ${this_ok} -eq 1 ]]; then
            ok=$((ok+1))
        else
            fail=$((fail+1))
        fi
    done

    log_info "Per-site results: ${ok} ok, ${fail} failed"
    rm -f "${BACKUP_DIR}/.sites"
}

phase_upload() {
    log_phase "PHASE 4/5  Uploading to remote"
    upload_backup || log_warn "Upload failed; local backup is still at ${BACKUP_DIR}"
}

phase_rotate() {
    log_phase "PHASE 5/5  Rotating old backups"
    rotate_backups
}

# ------------------------------------------------------------------------------
# Final report
# ------------------------------------------------------------------------------
print_report() {
    local now elapsed total_size
    now=$(date +%s)
    elapsed=$(( now - START_TS ))
    total_size=$(du -sh "${BACKUP_DIR}" 2>/dev/null | awk '{print $1}')
    cat <<EOF

${C_GREEN}${C_BOLD}
================================================================================
                 WordPress Auto Backup Complete
================================================================================${C_RESET}
  Duration  : ${elapsed}s
  Mode      : ${MODE}
  Size      : ${total_size}
  Location  : ${BACKUP_DIR}
  Log file  : ${LOG_FILE}
  Manifest  : ${BACKUP_DIR}/manifest.tsv

${C_CYAN}${C_BOLD}Next Steps${C_RESET}
  - Inspect the manifest:  cat ${BACKUP_DIR}/manifest.tsv
  - Verify the backup:     sudo ${SCRIPT_DIR}/scripts/verify.sh ${BACKUP_DIR}
  - See docs/RESTORE.md to restore a site.
================================================================================
EOF
}

# ------------------------------------------------------------------------------
# ERR trap + main
# ------------------------------------------------------------------------------
on_error() {
    local exit_code=$?
    local line_no=${1:-?}
    local src="${BASH_SOURCE[1]:-${SCRIPT_NAME}}"
    log_error "Backup failed at ${src}:${line_no} with exit code ${exit_code}"
    log_error "See ${LOG_FILE} for details."
    local elapsed=0
    [[ ${START_TS} -gt 0 ]] && elapsed=$(( $(date +%s) - START_TS ))
    notify "failure" "${elapsed}" || true
    exit "${exit_code}"
}
trap 'on_error ${LINENO}' ERR

main() {
    START_TS=$(date +%s)

    parse_args "$@"
    init_logging
    phase_preflight
    phase_discover
    phase_backup_sites
    phase_upload
    phase_rotate

    local elapsed
    elapsed=$(( $(date +%s) - START_TS ))

    trap - ERR

    notify "success" "${elapsed}"
    print_report
}

main "$@"
