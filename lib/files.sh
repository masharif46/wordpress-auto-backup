#!/usr/bin/env bash
# lib/files.sh - per-site WordPress filesystem archive

# Scope control (FILES_SCOPE in the config):
#   webroot (default) - the whole site dir (wp-admin, wp-includes, wp-content,
#                       wp-config.php, .htaccess, index.php, ...)
#   content           - only wp-content/ + wp-config.php (themes, plugins,
#                       uploads, wp-config). Smallest possible useful backup.
#   minimal           - only wp-config.php + wp-content/uploads + wp-content/mu-plugins.
#                       For servers that manage core+themes+plugins via CI/CD.

FILES_COMMON_EXCLUDES=(
    '*.log'
    'error_log'
    'wp-content/cache/*'
    'wp-content/wflogs/*'
    'wp-content/upgrade/*'
    'wp-content/backups/*'
    'wp-content/backup-*/*'
    'wp-content/ai1wm-backups/*'
    'wp-content/updraft/*'
    '.DS_Store'
    'Thumbs.db'
    '*.swp'
    '*~'
)

# ------------------------------------------------------------------------------
# Compute (site, -C base, relative paths, extra excludes) for the scope.
# ------------------------------------------------------------------------------
_scope_paths() {
    local site="$1"
    local scope="$2"
    local base rel
    base=$(dirname "${site}")
    rel=$(basename "${site}")

    case "${scope}" in
        webroot|"")
            printf 'BASE=%s\n' "${base}"
            printf 'PATHS=%s\n' "${rel}"
            ;;
        content)
            printf 'BASE=%s\n' "${site}"
            # Paths are relative to -C ${site}
            local paths=("wp-content" "wp-config.php")
            [[ -f "${site}/.htaccess" ]] && paths+=(".htaccess")
            printf 'PATHS=%s\n' "${paths[*]}"
            ;;
        minimal)
            printf 'BASE=%s\n' "${site}"
            local paths=("wp-config.php")
            [[ -d "${site}/wp-content/uploads" ]]    && paths+=("wp-content/uploads")
            [[ -d "${site}/wp-content/mu-plugins" ]] && paths+=("wp-content/mu-plugins")
            printf 'PATHS=%s\n' "${paths[*]}"
            ;;
        *)
            log_error "Unknown FILES_SCOPE: ${scope}"
            return 1 ;;
    esac
}

# ------------------------------------------------------------------------------
backup_site_files() {
    local site="$1"
    local slug
    slug=$(site_slug "${site}")

    local dest="${BACKUP_DIR}/${slug}"
    local out="${dest}/files.tar.gz"
    run_cmd "mkdir -p '${dest}'"

    local scope="${FILES_SCOPE:-webroot}"

    local scope_info base paths
    scope_info=$(_scope_paths "${site}" "${scope}") || return 1
    base=$(awk -F= '/^BASE=/{print substr($0,6); exit}' <<<"${scope_info}")
    paths=$(awk -F= '/^PATHS=/{print substr($0,7); exit}' <<<"${scope_info}")

    if [[ ${DRY_RUN} -eq 1 ]]; then
        log_info "[DRY-RUN] tar -C ${base} -czf ${out} ${paths}"
        return 0
    fi

    log_info "  archiving files (${scope} scope) for ${slug}"

    local -a tar_args=(
        --create
        --gzip
        --preserve-permissions
        --ignore-failed-read
        --one-file-system
        --file "${out}"
        -C "${base}"
    )
    local excl
    for excl in "${FILES_COMMON_EXCLUDES[@]}"; do
        tar_args+=(--exclude="${excl}")
    done
    # User-supplied extras from the config:
    if [[ -n "${FILES_EXTRA_EXCLUDES:-}" ]]; then
        local e
        for e in ${FILES_EXTRA_EXCLUDES}; do
            tar_args+=(--exclude="${e}")
        done
    fi

    # shellcheck disable=SC2086
    # Intentional word-splitting on ${paths} — tar needs separate args.
    if ! tar "${tar_args[@]}" ${paths} 2>>"${LOG_FILE}"; then
        log_error "tar failed for ${slug}"
        return 1
    fi
    if [[ ! -s "${out}" ]]; then
        log_warn "Archive for ${slug} is empty"
        rm -f "${out}"
        return 1
    fi
    record_artifact "${slug}" "files" "${out}"
}
