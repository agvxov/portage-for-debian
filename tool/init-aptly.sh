#!/bin/sh
set -eu

PROJECT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)"
APTLY_CONFIG="${PROJECT_DIR}/aptly.conf"
GNUPGHOME="${PROJECT_DIR}/.env"
REPOSITORY_NAME='portage'
SIGNING_UID='Portage repository <portage@localhost>'

cd -- "$PROJECT_DIR"
export GNUPGHOME
umask 077

mkdir --parents -- "$GNUPGHOME"
chmod 700 -- "$GNUPGHOME"

if ! command -v aptly >/dev/null 2>&1; then
    printf 'Required command not found: aptly\n' >&2
    exit 1
fi
if ! command -v gpg >/dev/null 2>&1; then
    printf 'Required command not found: gpg\n' >&2
    exit 1
fi
if [ ! -f "$APTLY_CONFIG" ]; then
    printf 'Aptly configuration not found: %s\n' "$APTLY_CONFIG" >&2
    exit 1
fi

SECRET_KEYS="$(gpg --batch --with-colons --list-secret-keys)"
if ! printf '%s\n' "$SECRET_KEYS" | grep -q '^sec:'; then
    gpg --batch --pinentry-mode loopback --passphrase '' \
        --quick-generate-key "$SIGNING_UID" rsa3072 sign 0
fi

SIGNING_FINGERPRINT="$(gpg --batch --with-colons --list-secret-keys \
    | awk -F: '$1 == "fpr" { print $10; exit }')"
if [ -z "$SIGNING_FINGERPRINT" ]; then
    printf 'Could not find a secret signing key in %s\n' "$GNUPGHOME" >&2
    exit 1
fi

GPG_CONFIG="${GNUPGHOME}/gpg.conf"
if [ -f "$GPG_CONFIG" ] && grep -q '^[[:space:]]*default-key[[:space:]]' "$GPG_CONFIG"; then
    sed -i "s/^[[:space:]]*default-key[[:space:]].*/default-key ${SIGNING_FINGERPRINT}/" "$GPG_CONFIG"
else
    printf 'default-key %s\n' "$SIGNING_FINGERPRINT" >> "$GPG_CONFIG"
fi
chmod 600 -- "$GPG_CONFIG"

PUBLIC_DIR="${PROJECT_DIR}/aptly/public"
mkdir --parents -- "$PUBLIC_DIR"
chmod 755 -- "${PROJECT_DIR}/aptly" "$PUBLIC_DIR"
gpg --batch --yes --output "${PUBLIC_DIR}/repo-signing-key.gpg" --export "$SIGNING_FINGERPRINT"
gpg --batch --yes --armor --output "${PUBLIC_DIR}/repo-signing-key.asc" --export "$SIGNING_FINGERPRINT"
chmod 644 -- "${PUBLIC_DIR}/repo-signing-key.gpg" "${PUBLIC_DIR}/repo-signing-key.asc"

if aptly -config "$APTLY_CONFIG" repo show "$REPOSITORY_NAME" >/dev/null 2>&1; then
    printf 'Aptly repository already exists: %s\n' "$REPOSITORY_NAME"
    exit 0
fi

aptly -config "$APTLY_CONFIG" repo create \
    --comment='Portage packages built by this project' \
    --component=main \
    --distribution=portage \
    "$REPOSITORY_NAME"