#!/bin/bash
set -o errexit
set -o nounset
set -o pipefail

base_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

usage() {
    printf 'Usage: %s [options]\n' "$(basename -- "$0")"
    printf '\nInstall host dependencies and initialize Portage, virtualenv, and Aptly.\n'
    printf '\nOptions:\n'
    printf '  -h, --help    Show this help message and exit\n'
}

if [[ $# -gt 0 ]]; then
    if [[ $# -eq 1 && ( "$1" == '-h' || "$1" == '--help' ) ]]; then
        usage
        exit 0
    fi
    usage >&2
    exit 1
fi

if [[ "${EUID}" -ne 0 ]]; then
    printf '%s: must be run as root\n' "$(basename -- "$0")" >&2
    exit 1
fi

cd -- "${base_dir}"

if ! getent group portage >/dev/null; then
    groupadd --system --gid 250 portage
fi

if ! getent passwd portage >/dev/null; then
    useradd --system --uid 250 --gid 250 --home-dir /var/tmp/portage --shell /bin/false portage
fi

"${base_dir}/tool/apt-install.sh"
"${base_dir}/tool/gem-install.sh"
"${base_dir}/tool/init-aptly.sh"
"${base_dir}/tool/register-apt-source.sh"

cp --archive --no-clobber -- "${base_dir}/tool/portage-default/." "${base_dir}/portage/"

if [[ ! -d "${base_dir}/portage/source" ]]; then
    mkdir --parents -- "${base_dir}/portage"
    git clone --depth 1 https://github.com/gentoo/portage.git "${base_dir}/portage/source"
fi

if [[ ! -x "${base_dir}/portage/venv/bin/python" ]]; then
    python3 -m venv "${base_dir}/portage/venv"
fi

if ! "${base_dir}/portage/venv/bin/python" -c 'import gemato.openpgp' 2>/dev/null; then
    "${base_dir}/portage/venv/bin/python" -m pip install 'gemato>=14.5'
fi

ln --symbolic --force --no-target-directory venv/share "${base_dir}/portage/share"
ln --symbolic --force --no-target-directory ../../source/cnf/sets/portage.conf "${base_dir}/portage/etc/portage/sets.conf"

perl "${base_dir}/tool/alias-symlinker.pl" "${base_dir}/portage/venv/bin/"
