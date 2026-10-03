#!/bin/bash
set -o errexit
set -o nounset
set -o pipefail

# Script location defines the repository root
BASE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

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
VENV_SHARE="${BASE_DIR}/portage/venv/share"

# Handle arbitrary category slashes (e.g., app-text/tree) by creating parent hierarchy
mkdir --parents "${TARGET_DIR}"

# Ensure Portage finds required static globals and templates
ln --symbolic --force --no-dereference "${VENV_SHARE}" "${TARGET_DIR}/share"

# Export environment constants for isolated execution
# Note: Using absolute paths avoids directory-shift faults during ebuild phases
export PORTAGE_CONFIGROOT="${BASE_DIR}"
export PORTAGE_OVERRIDE_EPREFIX="${TARGET_DIR}"

# Execute package emergence
emerge --verbose "${PACKAGE}"
