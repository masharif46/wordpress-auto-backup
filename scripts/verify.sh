#!/usr/bin/env bash
#
# scripts/verify.sh — sanity-check a completed WordPress backup directory.
#
# Walks manifest.tsv and gunzip/tar-tests every artifact.
# Exits 0 if every artifact passes, 1 otherwise.
#
# Usage:
#   sudo ./scripts/verify.sh /backup/wordpress/2026-04-17_024500

set -Eeuo pipefail

RED=$'\033[0;31m'; GRN=$'\033[0;32m'; RST=$'\033[0m'

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 /backup/wordpress/YYYY-MM-DD_HHMMSS" >&2
    exit 64
fi

DIR="$1"
if [[ ! -d "${DIR}" ]]; then
    echo "Not a directory: ${DIR}" >&2
    exit 1
fi
MANIFEST="${DIR}/manifest.tsv"
if [[ ! -f "${MANIFEST}" ]]; then
    echo "Missing manifest.tsv in ${DIR}" >&2
    exit 1
fi

fail=0
ok=0

check() {
    local site="$1" kind="$2" path="$3"
    if [[ ! -s "${path}" ]]; then
        printf '%b[FAIL]%b %s/%s  missing or empty: %s\n' "${RED}" "${RST}" "${site}" "${kind}" "${path}"
        fail=$((fail+1))
        return
    fi
    case "${kind}" in
        db)
            if gzip -t -- "${path}" 2>/dev/null; then
                printf '%b[ OK ]%b %s/%s  %s\n' "${GRN}" "${RST}" "${site}" "${kind}" "${path}"
                ok=$((ok+1))
            else
                printf '%b[FAIL]%b %s/%s  corrupt gzip: %s\n' "${RED}" "${RST}" "${site}" "${kind}" "${path}"
                fail=$((fail+1))
            fi ;;
        files)
            if gzip -t -- "${path}" 2>/dev/null && tar -tzf "${path}" >/dev/null 2>&1; then
                printf '%b[ OK ]%b %s/%s  %s\n' "${GRN}" "${RST}" "${site}" "${kind}" "${path}"
                ok=$((ok+1))
            else
                printf '%b[FAIL]%b %s/%s  corrupt tarball: %s\n' "${RED}" "${RST}" "${site}" "${kind}" "${path}"
                fail=$((fail+1))
            fi ;;
        *)
            printf '%b[ OK ]%b %s/%s  %s\n' "${GRN}" "${RST}" "${site}" "${kind}" "${path}"
            ok=$((ok+1)) ;;
    esac
}

echo "==== wordpress-auto-backup verify: ${DIR} ===="
while IFS=$'\t' read -r site kind _ path; do
    [[ -z "${site}" ]] && continue
    check "${site}" "${kind}" "${path}"
done < "${MANIFEST}"

echo "----------------------------------------------"
if [[ ${fail} -gt 0 ]]; then
    printf '%b%d failed%b, %d ok\n' "${RED}" "${fail}" "${RST}" "${ok}"
    exit 1
fi
printf '%ball %d artifacts verified%b\n' "${GRN}" "${ok}" "${RST}"
