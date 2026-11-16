#!/bin/bash
# Atom validation is delegated to emerge so its standard suggestions are shown.
set -o errexit
set -o nounset
set -o pipefail

# Script location defines the repository root
BASE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
PORTAGE_DIR="${BASE_DIR}/portage"
export VIRTUAL_ENV="${PORTAGE_DIR}/venv"
export PATH="${VIRTUAL_ENV}/bin:${PORTAGE_DIR}/source/bin:${PATH}"

print_help() {
    echo "Usage: $(basename -- "$0") <category/package>"
    echo ""
    echo "Compiles and merges a Portage package into an isolated prefix directory."
    echo ""
    echo "Arguments:"
    echo "  <category/package>  Atom identifier in the Gentoo repository (e.g. app-text/tree)"
    echo ""
    echo "Options:"
    echo "  --help, -h          Display this diagnostic message and exit"
}

# Assert argument count and handle help flags
if [[ $# -ne 1 || "$1" == "--help" || "$1" == "-h" ]]; then
    print_help
    [[ $# -eq 1 && ("$1" == "--help" || "$1" == "-h") ]] && exit 0
    exit 1
fi

PACKAGE="$1"
TARGET_DIR="${BASE_DIR}/out/${PACKAGE}"
REPO_DIR="${PORTAGE_DIR}/var/db/repos/gentoo"
SYNC_PENDING="${PORTAGE_DIR}/var/db/repos/.gentoo-sync-pending"
KEY_FILE="${PORTAGE_DIR}/var/cache/gentoo-service-keys.gpg"
GIT_CONFIG_INDEX="${GIT_CONFIG_COUNT:-0}"
export "GIT_CONFIG_KEY_${GIT_CONFIG_INDEX}=safe.directory"
export "GIT_CONFIG_VALUE_${GIT_CONFIG_INDEX}=${REPO_DIR}"
export GIT_CONFIG_COUNT="$((GIT_CONFIG_INDEX + 1))"

if [[ ! -x "${VIRTUAL_ENV}/bin/python" ]]; then
    python3 -m venv "${VIRTUAL_ENV}"
fi
if [[ ! -e "${VIRTUAL_ENV}/bin/gtar" ]]; then
    perl "${BASE_DIR}/tool/alias-symlinker.pl" "${VIRTUAL_ENV}/bin"
fi

export PORTAGE_CONFIGROOT="${PORTAGE_DIR}"
export PORTAGE_OVERRIDE_EPREFIX="${PORTAGE_DIR}"
if [[ ! -d "${REPO_DIR}" || -e "${SYNC_PENDING}" ]]; then
    if [[ -d "${REPO_DIR}/.git" ]]; then
        REPO_STATUS="$(git -C "${REPO_DIR}" status --porcelain --untracked-files=normal --ignored)"
        if [[ -n "${REPO_STATUS}" ]]; then
            printf 'Cannot retry sync: %s has local changes.\n' "${REPO_DIR}" >&2
            exit 1
        fi
    fi
    mkdir --parents "$(dirname -- "${SYNC_PENDING}")" "$(dirname -- "${KEY_FILE}")"
    touch -- "${SYNC_PENDING}"
    if ! "${VIRTUAL_ENV}/bin/python" -c 'import gemato.openpgp' 2>/dev/null; then
        "${VIRTUAL_ENV}/bin/python" -m pip install 'gemato>=14.5'
    fi
    if [[ ! -f "${KEY_FILE}" ]]; then
        curl --fail --location --output "${KEY_FILE}.tmp" https://qa-reports.gentoo.org/output/service-keys.gpg
        mv -- "${KEY_FILE}.tmp" "${KEY_FILE}"
    fi
    emerge --sync gentoo
    rm -- "${SYNC_PENDING}"
fi
emerge --pretend --verbose -- "${PACKAGE}"

# Handle arbitrary category slashes (e.g., app-text/tree) by creating parent hierarchy
mkdir --parents "${TARGET_DIR}"

# Export environment constants for isolated execution
# Note: Using absolute paths avoids directory-shift faults during ebuild phases
export PORTAGE_OVERRIDE_EPREFIX="${TARGET_DIR}"

# Execute package emergence
emerge --verbose -- "${PACKAGE}"
