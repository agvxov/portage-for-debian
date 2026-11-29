#!/bin/bash
set -o errexit
set -o nounset
set -o pipefail

BASE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
APTLY="${BASE_DIR}/tool/aptly"
REPOSITORY_NAME='portage'
DISTRIBUTION='portage'

usage() {
	printf 'Usage: %s <deb-file-or-package-prefix>\n' "$(basename -- "$0")"
	printf '\nAdd a Debian package to the project Aptly repository and publish it.\n'
	printf '\nArguments:\n'
	printf '  <deb-file-or-package-prefix>  A .deb file or prefix (e.g. out/PACKAGE/app-text-tree)\n'
	printf '\nOptions:\n'
	printf '  -h, --help                   Show this help and exit\n'
}

if [[ $# -ne 1 || "$1" == '-h' || "$1" == '--help' ]]; then
	usage
	if [[ $# -eq 1 && ( "$1" == '-h' || "$1" == '--help' ) ]]; then
		exit 0
	fi
	exit 1
fi

if [[ "$1" == /* ]]; then
	PACKAGE_PATH="$1"
else
	PACKAGE_PATH="${BASE_DIR}/$1"
fi

if [[ -f "$PACKAGE_PATH" && "$PACKAGE_PATH" == *.deb ]]; then
	PACKAGE_FILE="$PACKAGE_PATH"
else
	shopt -s nullglob
	PACKAGE_FILES=()
	for candidate in "${PACKAGE_PATH}.deb" "${PACKAGE_PATH}"_*.deb; do
		if [[ -f "$candidate" ]]; then
			PACKAGE_FILES+=("$candidate")
		fi
	done
	if [[ ${#PACKAGE_FILES[@]} -eq 0 ]]; then
		printf 'No Debian package found for: %s\n' "$1" >&2
		exit 1
	fi
	if [[ ${#PACKAGE_FILES[@]} -ne 1 ]]; then
		printf 'Multiple Debian packages match; specify an exact .deb file:\n' >&2
		printf '  %s\n' "${PACKAGE_FILES[@]}" >&2
		exit 1
	fi
	PACKAGE_FILE="${PACKAGE_FILES[0]}"
fi

"$APTLY" repo add "$REPOSITORY_NAME" "$PACKAGE_FILE"
if "$APTLY" publish show "$DISTRIBUTION" >/dev/null 2>&1; then
	"$APTLY" publish update "$DISTRIBUTION"
else
	"$APTLY" publish repo --distribution="$DISTRIBUTION" "$REPOSITORY_NAME"
fi

printf 'Published Debian package: %s\n' "$PACKAGE_FILE"
