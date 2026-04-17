#!/usr/bin/env bash
# lib/database.sh - per-site WordPress database dump

# Strategies (pick per-site at runtime):
#   1. wp-cli:    `wp db export` — handles multisite correctly, respects the
#                 site's own DB_HOST/charset settings, and runs as the site
#                 user to avoid permission surprises. Preferred.
#   2. mysqldump: direct. Uses credentials from wp-config.php. Falls back
#                 here if wp-cli isn't installed or fails.
#
# Scope (DB_DUMP_SCOPE in the config):
#   prefix  (default): only tables matching ${table_prefix}* — safe when
#                      multiple WP installs share a database.
#   full:              whole database, including any non-WP tables.

# ------------------------------------------------------------------------------
_have_wp_cli() {
    command -v wp &>/dev/null
}

_wp_cli_args() {
    # wp-cli prefers running as the file-owner to match WP's own checks.
    local site="$1"
    local owner
    owner=$(stat -c '%U' "${site}/wp-config.php" 2>/dev/null || echo root)
    if [[ "${owner}" != "$(id -un)" ]]; then
        echo "sudo -u ${owner} wp --path=${site} --allow-root"
    else
        echo "wp --path=${site}"
    fi
}

# ------------------------------------------------------------------------------
# Dump via wp-cli.
# ------------------------------------------------------------------------------
_dump_wp_cli() {
    local site="$1"
    local out="$2"
    local slug="$3"

    local cmd
    cmd=$(_wp_cli_args "${site}")
    if [[ ${DRY_RUN} -eq 1 ]]; then
        log_info "[DRY-RUN] ${cmd} db export - | gzip -c > ${out}"
        return 0
    fi

    log_info "  dumping DB (wp-cli) for ${slug}"
    if ! eval "${cmd}" db export - 2>>"${LOG_FILE}" | gzip -c > "${out}"; then
        log_warn "wp-cli export failed for ${slug}; trying mysqldump"
        rm -f "${out}"
        return 1
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Dump via mysqldump.
# ------------------------------------------------------------------------------
_dump_mysqldump() {
    local site="$1"
    local out="$2"
    local slug="$3"

    local db user pass host prefix scope
    db="${WP_DB_NAME[${site}]}"
    user="${WP_DB_USER[${site}]}"
    pass="${WP_DB_PASSWORD[${site}]}"
    host="${WP_DB_HOST[${site}]}"
    prefix="${WP_TABLE_PREFIX[${site}]}"
    scope="${DB_DUMP_SCOPE:-prefix}"

    # DB_HOST can be "host:port" or "host:/path/to/socket.sock".
    local conn_host="${host}"
    local conn_port=""
    local conn_socket=""
    if [[ "${host}" == *:* ]]; then
        local tail="${host#*:}"
        conn_host="${host%%:*}"
        if [[ "${tail}" == /* ]]; then
            conn_socket="${tail}"
        else
            conn_port="${tail}"
        fi
    fi

    local -a mysqldump_args=(
        --single-transaction --quick --routines --triggers --events
        --hex-blob --skip-lock-tables --default-character-set=utf8mb4
        --user="${user}"
        --host="${conn_host}"
    )
    [[ -n "${conn_port}" ]]   && mysqldump_args+=(--port="${conn_port}")
    [[ -n "${conn_socket}" ]] && mysqldump_args+=(--socket="${conn_socket}")

    # Determine the table list.
    local -a tables=()
    if [[ "${scope}" == "prefix" ]]; then
        local mysql_args=(--user="${user}" --host="${conn_host}" -N -B)
        [[ -n "${conn_port}" ]]   && mysql_args+=(--port="${conn_port}")
        [[ -n "${conn_socket}" ]] && mysql_args+=(--socket="${conn_socket}")
        if [[ ${DRY_RUN} -eq 1 ]]; then
            log_info "[DRY-RUN] mysql ... -e 'SHOW TABLES LIKE \"${prefix}%\"' ${db}"
        else
            local raw
            if ! raw=$(MYSQL_PWD="${pass}" mysql "${mysql_args[@]}" \
                        -e "SHOW TABLES LIKE '${prefix}%'" "${db}" 2>>"${LOG_FILE}"); then
                log_warn "Could not list tables for ${slug} (db=${db}); dumping full database"
                scope="full"
            else
                while IFS= read -r t; do
                    [[ -n "${t}" ]] && tables+=("${t}")
                done <<<"${raw}"
            fi
        fi
    fi

    if [[ ${DRY_RUN} -eq 1 ]]; then
        log_info "[DRY-RUN] mysqldump ${mysqldump_args[*]} ${db} [${scope}-scope] | gzip > ${out}"
        return 0
    fi

    log_info "  dumping DB (mysqldump, ${scope}-scope) for ${slug}"

    local rc=0
    if [[ "${scope}" == "prefix" && ${#tables[@]} -gt 0 ]]; then
        if ! MYSQL_PWD="${pass}" mysqldump "${mysqldump_args[@]}" \
             "${db}" "${tables[@]}" 2>>"${LOG_FILE}" | gzip -c > "${out}"; then
            rc=1
        fi
    else
        if ! MYSQL_PWD="${pass}" mysqldump "${mysqldump_args[@]}" \
             --add-drop-database --databases "${db}" 2>>"${LOG_FILE}" | gzip -c > "${out}"; then
            rc=1
        fi
    fi

    if [[ ${rc} -ne 0 ]]; then
        log_error "mysqldump failed for ${slug}"
        rm -f "${out}"
        return 1
    fi
    if [[ ! -s "${out}" ]]; then
        log_warn "Dump for ${slug} is empty"
        rm -f "${out}"
        return 1
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Public entry point.
# ------------------------------------------------------------------------------
backup_site_database() {
    local site="$1"
    local slug
    slug=$(site_slug "${site}")

    local dest="${BACKUP_DIR}/${slug}"
    local out="${dest}/db.sql.gz"
    run_cmd "mkdir -p '${dest}'"

    local use_cli="${USE_WP_CLI:-auto}"
    local did_cli=0

    case "${use_cli}" in
        yes|auto)
            if _have_wp_cli; then
                if _dump_wp_cli "${site}" "${out}" "${slug}"; then
                    did_cli=1
                fi
            elif [[ "${use_cli}" == "yes" ]]; then
                log_warn "USE_WP_CLI=yes but 'wp' not in PATH; falling back to mysqldump"
            fi ;;
    esac

    if [[ ${did_cli} -eq 0 ]]; then
        if ! _dump_mysqldump "${site}" "${out}" "${slug}"; then
            return 1
        fi
    fi

    record_artifact "${slug}" "db" "${out}"
}
