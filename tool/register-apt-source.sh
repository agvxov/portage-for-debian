#!/bin/sh
# Register the project's Aptly repository as a local apt source on this host.
# Uses a file: URI, so the pipeline does not need lighttpd running to install its own packages.
set -eu

PROJECT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)"
PUBLIC_DIR="${PROJECT_DIR}/aptly/public"
KEY_SRC="${PUBLIC_DIR}/repo-signing-key.gpg"
KEY_DST=/etc/apt/keyrings/portage-local.gpg
LIST_DST=/etc/apt/sources.list.d/portage-local.list

if [ "$(id -u)" -ne 0 ]; then
    printf 'Must be run as root to register the apt source.\n' >&2
    exit 1
fi
if [ ! -f "$KEY_SRC" ]; then
    printf 'Signing key not found: %s (run tool/init-aptly.sh first)\n' "$KEY_SRC" >&2
    exit 1
fi

ARCH="$(dpkg --print-architecture)"

install -d -m 0755 /etc/apt/keyrings
install -m 0644 -- "$KEY_SRC" "$KEY_DST"
printf 'deb [arch=%s signed-by=%s] file:%s portage main\n' "$ARCH" "$KEY_DST" "$PUBLIC_DIR" > "$LIST_DST"
chmod 0644 "$LIST_DST"
printf 'Registered apt source: %s\n' "$LIST_DST"
