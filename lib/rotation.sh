#!/usr/bin/env bash
# lib/rotation.sh - retention / cleanup of old backups

# Layout:
#   ${BACKUP_ROOT}/
#     2026-04-17_020000/
#       site1.example.com/{db.sql.gz, files.tar.gz}
#       site2.example.com/{db.sql.gz, files.tar.gz}
#       manifest.tsv
#     2026-04-16_020000/
#     ...
#
# RETENTION_DAYS   : keep the newest N daily runs (default 7)
# RETENTION_WEEKLY : also keep the newest run of each of the last N ISO weeks
# RETENTION_MONTHLY: also keep the newest run of each of the last N months
#
# Rotation refuses to delete any directory not under BACKUP_ROOT and
# matching the timestamp naming, so a misconfigured BACKUP_ROOT can't
# wipe user data.

_is_backup_dir() {
    local d="$1"
    [[ "${d}" == "${BACKUP_ROOT}"/* ]] || return 1
    local base
    base=$(basename "${d}")
    [[ "${base}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{6}$ ]]
}

list_backup_dirs() {
    find "${BACKUP_ROOT}" -maxdepth 1 -mindepth 1 -type d \
        -regextype posix-extended \
        -regex '.*/[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{6}$' \
        2>/dev/null | sort
}

rotate_backups() {
    local keep_days="${RETENTION_DAYS:-7}"
    local keep_weekly="${RETENTION_WEEKLY:-0}"
    local keep_monthly="${RETENTION_MONTHLY:-0}"

    log_info "Applying retention: daily=${keep_days} weekly=${keep_weekly} monthly=${keep_monthly}"

    local all=()
    mapfile -t all < <(list_backup_dirs)
    if [[ ${#all[@]} -eq 0 ]]; then
        log_debug "Nothing to rotate"
        return 0
    fi

    declare -A keep=()
    local i n=${#all[@]}

    # Daily.
    for (( i=0; i<keep_days && i<n; i++ )); do
        keep["${all[n-1-i]}"]=1
    done

    # Weekly.
    if [[ ${keep_weekly} -gt 0 ]]; then
        declare -A seen_week=()
        local d week
        for (( i=n-1; i>=0; i-- )); do
            d="${all[i]}"
            local base iso
            base=$(basename "${d}")
            iso="${base%%_*}"
            week=$(date -d "${iso}" +'%G-W%V' 2>/dev/null || echo "unknown")
            if [[ -z "${seen_week[${week}]:-}" ]]; then
                seen_week[${week}]=1
                keep["${d}"]=1
                [[ ${#seen_week[@]} -ge ${keep_weekly} ]] && break
            fi
        done
    fi

    # Monthly.
    if [[ ${keep_monthly} -gt 0 ]]; then
        declare -A seen_month=()
        local d month
        for (( i=n-1; i>=0; i-- )); do
            d="${all[i]}"
            local base
            base=$(basename "${d}")
            month="${base:0:7}"
            if [[ -z "${seen_month[${month}]:-}" ]]; then
                seen_month[${month}]=1
                keep["${d}"]=1
                [[ ${#seen_month[@]} -ge ${keep_monthly} ]] && break
            fi
        done
    fi

    # Sweep.
    local removed=0 d
    for d in "${all[@]}"; do
        if [[ -n "${keep[${d}]:-}" ]]; then
            log_debug "Keep: ${d}"
            continue
        fi
        if ! _is_backup_dir "${d}"; then
            log_warn "Refusing to delete non-backup dir: ${d}"
            continue
        fi
        if [[ ${DRY_RUN} -eq 1 ]]; then
            log_info "[DRY-RUN] rm -rf ${d}"
        else
            log_info "Rotating out: ${d}"
            rm -rf --one-file-system -- "${d}" || log_warn "Could not remove ${d}"
            removed=$((removed+1))
        fi
    done
    log_info "Rotation complete: kept ${#keep[@]}, removed ${removed}"
}
