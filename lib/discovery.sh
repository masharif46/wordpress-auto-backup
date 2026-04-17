#!/usr/bin/env bash
# The WP_* associative arrays declared below are written here and read
# by lib/database.sh via `${WP_DB_NAME[${site}]}` etc. ShellCheck can't
# follow the dynamic `source "${LIB_DIR}/${lib}.sh"` loop that ties the
# two files together, so it reports SC2034 "unused". Silence at file
# level.
# shellcheck disable=SC2034
#
# lib/discovery.sh - find WordPress installations and parse wp-config.php

# Two modes:
#   1. Explicit list from config: WP_SITES=("/var/www/site1" "/var/www/site2")
#   2. Autodiscovery: WP_AUTODISCOVER_ROOTS=("/var/www" "/home/*/public_html")
#      — recursively finds every directory containing a wp-config.php.
#
# Per-site metadata is cached in an associative array keyed by the site
# path, populated by wp_parse_config().

declare -gA WP_DB_NAME WP_DB_USER WP_DB_PASSWORD WP_DB_HOST WP_TABLE_PREFIX WP_IS_MULTISITE

# ------------------------------------------------------------------------------
# Resolve WP_SITES: either the explicit list or the autodiscovered set.
# ------------------------------------------------------------------------------
discover_sites() {
    local -a sites=()
    if [[ ${#WP_SITES[@]:-0} -gt 0 ]]; then
        log_info "Using explicit WP_SITES list (${#WP_SITES[@]} entries)"
        sites=("${WP_SITES[@]}")
    elif [[ ${#WP_AUTODISCOVER_ROOTS[@]:-0} -gt 0 ]]; then
        log_info "Autodiscovering WordPress installations under: ${WP_AUTODISCOVER_ROOTS[*]}"
        local root
        local -a found=()
        for root in "${WP_AUTODISCOVER_ROOTS[@]}"; do
            # Expand globs like /home/*/public_html
            local expanded
            for expanded in ${root}; do
                [[ -d "${expanded}" ]] || continue
                while IFS= read -r cfg; do
                    found+=("$(dirname "${cfg}")")
                done < <(find "${expanded}" -maxdepth "${AUTODISCOVER_MAX_DEPTH:-4}" \
                             -name 'wp-config.php' -type f 2>/dev/null | sort -u)
            done
        done
        # Dedupe.
        local s
        local -A seen=()
        for s in "${found[@]}"; do
            if [[ -z "${seen[${s}]:-}" ]]; then
                seen[${s}]=1
                sites+=("${s}")
            fi
        done
    else
        log_error "Neither WP_SITES nor WP_AUTODISCOVER_ROOTS is set in the config"
        return 1
    fi

    if [[ ${#sites[@]} -eq 0 ]]; then
        log_error "No WordPress installations found"
        return 1
    fi

    # Emit to stdout for the caller to mapfile.
    local s
    for s in "${sites[@]}"; do
        printf '%s\n' "${s}"
    done
}

# ------------------------------------------------------------------------------
# Parse wp-config.php.
# Sets the associative-array entries for this site.
# ------------------------------------------------------------------------------
wp_parse_config() {
    local site="$1"
    local cfg="${site}/wp-config.php"
    if [[ ! -f "${cfg}" ]]; then
        log_error "wp-config.php not found at ${cfg}"
        return 1
    fi
    if [[ ! -r "${cfg}" ]]; then
        log_error "wp-config.php not readable at ${cfg} (run as root or the site user)"
        return 1
    fi

    local name user pass host prefix multisite

    # Prefer PHP if available — handles any valid PHP syntax (constants
    # defined in included files, conditional blocks, WP_CONFIG_PATH
    # overrides, etc.).
    if command -v php &>/dev/null; then
        local script
        script=$(cat <<'PHP'
define('ABSPATH', __DIR__ . '/');
if (!defined('WPINC')) define('WPINC', 'wp-includes');
require $argv[1];
echo "NAME=" . DB_NAME . "\n";
echo "USER=" . DB_USER . "\n";
echo "PASS=" . DB_PASSWORD . "\n";
echo "HOST=" . DB_HOST . "\n";
echo "PREFIX=" . (isset($table_prefix) ? $table_prefix : 'wp_') . "\n";
echo "MULTISITE=" . (defined('MULTISITE') && MULTISITE ? '1' : '0') . "\n";
PHP
)
        local out
        if out=$(php -r "${script}" "${cfg}" 2>/dev/null); then
            name=$(awk -F= '/^NAME=/{print substr($0,6); exit}' <<<"${out}")
            user=$(awk -F= '/^USER=/{print substr($0,6); exit}' <<<"${out}")
            pass=$(awk -F= '/^PASS=/{print substr($0,6); exit}' <<<"${out}")
            host=$(awk -F= '/^HOST=/{print substr($0,6); exit}' <<<"${out}")
            prefix=$(awk -F= '/^PREFIX=/{print substr($0,8); exit}' <<<"${out}")
            multisite=$(awk -F= '/^MULTISITE=/{print substr($0,11); exit}' <<<"${out}")
        fi
    fi

    # Fallback: regex parse. Works for the standard wp-config.php layout
    # with single-line define() calls. Fails on clever setups — install
    # PHP CLI for those.
    if [[ -z "${name:-}" ]]; then
        log_debug "PHP unavailable or failed; falling back to regex parse of ${cfg}"
        name=$(sed -nE "s/^[[:space:]]*define\([[:space:]]*['\"]DB_NAME['\"][[:space:]]*,[[:space:]]*['\"]([^'\"]*)['\"].*/\1/p"     "${cfg}" | head -1)
        user=$(sed -nE "s/^[[:space:]]*define\([[:space:]]*['\"]DB_USER['\"][[:space:]]*,[[:space:]]*['\"]([^'\"]*)['\"].*/\1/p"     "${cfg}" | head -1)
        pass=$(sed -nE "s/^[[:space:]]*define\([[:space:]]*['\"]DB_PASSWORD['\"][[:space:]]*,[[:space:]]*['\"]([^'\"]*)['\"].*/\1/p" "${cfg}" | head -1)
        host=$(sed -nE "s/^[[:space:]]*define\([[:space:]]*['\"]DB_HOST['\"][[:space:]]*,[[:space:]]*['\"]([^'\"]*)['\"].*/\1/p"     "${cfg}" | head -1)
        prefix=$(sed -nE "s/^[[:space:]]*\\\$table_prefix[[:space:]]*=[[:space:]]*['\"]([^'\"]*)['\"].*/\1/p" "${cfg}" | head -1)
        if grep -qE '^[[:space:]]*define\([[:space:]]*.MULTISITE.\s*,\s*true' "${cfg}"; then
            multisite=1
        else
            multisite=0
        fi
    fi

    prefix="${prefix:-wp_}"
    host="${host:-localhost}"

    if [[ -z "${name:-}" || -z "${user:-}" ]]; then
        log_error "Could not parse DB credentials from ${cfg}"
        return 1
    fi

    WP_DB_NAME[${site}]="${name}"
    WP_DB_USER[${site}]="${user}"
    WP_DB_PASSWORD[${site}]="${pass:-}"
    WP_DB_HOST[${site}]="${host}"
    WP_TABLE_PREFIX[${site}]="${prefix}"
    WP_IS_MULTISITE[${site}]="${multisite:-0}"

    log_debug "Parsed ${site}: db=${name} user=${user} host=${host} prefix=${prefix} multisite=${multisite:-0}"
    return 0
}

# ------------------------------------------------------------------------------
# WordPress version and core file status.
# ------------------------------------------------------------------------------
wp_version() {
    local site="$1"
    local version_file="${site}/wp-includes/version.php"
    if [[ -f "${version_file}" ]]; then
        sed -nE "s/^[[:space:]]*\\\$wp_version[[:space:]]*=[[:space:]]*['\"]([^'\"]*)['\"].*/\1/p" "${version_file}" | head -1
    else
        echo "unknown"
    fi
}
