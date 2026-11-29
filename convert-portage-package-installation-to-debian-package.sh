#!/bin/bash
set -o errexit
set -o nounset
set -o pipefail

BASE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
CONTROL_GENERATOR="${BASE_DIR}/tool/make-deb-control-file.pl"
OUT_DIR="${BASE_DIR}/out/PACKAGE/"
MAINTAINER='anon <anon@localhost>'

usage() {
	printf 'Usage: %s <portage-output-path>\n' "$(basename -- "$0")"
	printf '\nConvert a staged Portage installation into a Debian package.\n'
	printf '\nArguments:\n'
	printf '  <portage-output-path>  Staging directory under out/ (e.g. out/app-text/tree)\n'
	printf '\nOptions:\n'
	printf '  -h, --help             Show this help and exit\n'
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

if ! PACKAGE_DIR="$(realpath --canonicalize-existing -- "$PACKAGE_PATH")"; then
	printf 'Package path does not exist: %s\n' "$PACKAGE_PATH" >&2
	exit 1
fi
mkdir --parents -- "$OUT_DIR"
OUT_DIR="$(realpath --canonicalize-existing -- "$OUT_DIR")"

if [[ "$PACKAGE_DIR" != "$OUT_DIR/"* || ! -d "$PACKAGE_DIR" ]]; then
	printf 'Package path must be a directory under %s: %s\n' "$OUT_DIR" "$PACKAGE_DIR" >&2
	exit 1
fi
if [[ ! -f "$CONTROL_GENERATOR" ]]; then
	printf 'Control metadata generator not found: %s\n' "$CONTROL_GENERATOR" >&2
	exit 1
fi
if ! command -v fpm >/dev/null 2>&1; then
	printf 'Required command not found: fpm\n' >&2
	exit 1
fi

if ! CONTROL_OUTPUT="$(perl "$CONTROL_GENERATOR" "$PACKAGE_DIR" 2>&1 >/dev/null)"; then
	printf '%s\n' "$CONTROL_OUTPUT" >&2
	exit 1
fi

PACKAGE_NAME=''
VERSION=''
ARCHITECTURE=''
DESCRIPTION=''
while IFS= read -r control_line; do
	case "$control_line" in
		'Package: '*) PACKAGE_NAME="${control_line#Package: }" ;;
		'Version: '*) VERSION="${control_line#Version: }" ;;
		'Architecture: '*) ARCHITECTURE="${control_line#Architecture: }" ;;
		'Description: '*) DESCRIPTION="${control_line#Description: }" ;;
	esac
done <<< "$CONTROL_OUTPUT"

if [[ -z "$PACKAGE_NAME" || -z "$VERSION" || -z "$ARCHITECTURE" || -z "$DESCRIPTION" ]]; then
	printf 'Control metadata generator returned incomplete package metadata:\n%s\n' "$CONTROL_OUTPUT" >&2
	exit 1
fi

PACKAGE_FILE="${OUT_DIR}/${PACKAGE_NAME}_${VERSION}_${ARCHITECTURE}.deb"

fpm \
	--input-type dir \
	--output-type deb \
	--name "$PACKAGE_NAME" \
	--version "$VERSION" \
	--architecture "$ARCHITECTURE" \
	--maintainer "$MAINTAINER" \
	--description "$DESCRIPTION" \
	--chdir "$PACKAGE_DIR" \
	--package "$PACKAGE_FILE" \
	--exclude 'var/db/pkg' \
	--exclude 'var/db/pkg/**' \
	--exclude 'var/db/repos' \
	--exclude 'var/db/repos/**' \
	--exclude 'var/cache/edb' \
	--exclude 'var/cache/edb/**' \
	--exclude 'var/cache/binpkgs' \
	--exclude 'var/cache/binpkgs/**' \
	--exclude 'var/tmp/portage' \
	--exclude 'var/tmp/portage/**' \
	--exclude 'var/lib/portage' \
	--exclude 'var/lib/portage/**' \
	--exclude 'var/lib/gentoo/news' \
	--exclude 'var/lib/gentoo/news/**' \
	--exclude 'var/log/portage' \
	--exclude 'var/log/portage/**' \
	.

printf 'Created Debian package: %s\n' "$PACKAGE_FILE"
