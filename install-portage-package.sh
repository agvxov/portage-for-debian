#!/bin/bash
# Atom validation is delegated to Portage so standard atom syntax is supported.
set -o errexit
set -o nounset
set -o pipefail

base_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
portage_dir="${base_dir}/portage"
export VIRTUAL_ENV="${portage_dir}/venv"
export PATH="${VIRTUAL_ENV}/bin:${portage_dir}/source/bin:${PATH}"

usage() {
    printf 'Usage: %s [options] <atom>\n' "$(basename -- "$0")"
    printf '\nCompiles and stages a Portage package into an isolated root directory under out/.\n'
    printf '\nArguments:\n'
    printf '  <atom>        Portage package atom (e.g. app-text/tree or =app-text/tree-2.2.1::overlay)\n'
    printf '\nOptions:\n'
    printf '  --no-sync     Skip initial Gentoo repository bootstrap sync check\n'
    printf '  -h, --help    Show this help message and exit\n'
}

skip_sync=0
package_atom=''
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --no-sync)
            skip_sync=1
            shift
            ;;
        --)
            shift
            if [[ $# -gt 0 && -z "${package_atom}" ]]; then
                package_atom="$1"
                shift
            fi
            if [[ $# -gt 0 ]]; then
                usage >&2
                exit 1
            fi
            ;;
        -*)
            printf 'Unknown option: %s\n\n' "$1" >&2
            usage >&2
            exit 1
            ;;
        *)
            if [[ -n "${package_atom}" ]]; then
                usage >&2
                exit 1
            fi
            package_atom="$1"
            shift
            ;;
    esac
done

if [[ -z "${package_atom}" ]]; then
    usage >&2
    exit 1
fi

if [[ ! -x "${VIRTUAL_ENV}/bin/python" ]]; then
    python3 -m venv "${VIRTUAL_ENV}"
fi
if [[ ! -e "${VIRTUAL_ENV}/bin/gtar" ]]; then
    perl "${base_dir}/tool/alias-symlinker.pl" "${VIRTUAL_ENV}/bin"
fi

if ! package_cp="$("${VIRTUAL_ENV}/bin/python" -c '
import sys
sys.path.insert(0, sys.argv[1])
from portage.dep import Atom
from portage.exception import InvalidAtom
try:
    atom = Atom(sys.argv[2], allow_repo=True)
except InvalidAtom:
    sys.exit(1)
print(atom.cp)
' "${portage_dir}/source/lib" "${package_atom}")"; then
    printf 'Invalid Portage package atom: %s\n' "${package_atom}" >&2
    exit 1
fi

if [[ ! "${package_cp}" =~ ^[A-Za-z0-9+_.-]+/[A-Za-z0-9+_-]+$ ]]; then
    printf 'Resolved category/package path is unsafe: %s\n' "${package_cp}" >&2
    exit 1
fi

target_dir="${base_dir}/out/${package_cp}"
repo_dir="${portage_dir}/var/db/repos/gentoo"
sync_pending="${portage_dir}/var/db/repos/.gentoo-sync-pending"
key_file="${portage_dir}/var/cache/gentoo-service-keys.gpg"

mkdir --parents -- "${portage_dir}/etc"
touch -- "${portage_dir}/etc/gitconfig"
export GIT_CONFIG_SYSTEM="${portage_dir}/etc/gitconfig"
export PORTAGE_CONFIGROOT="${portage_dir}"
export PORTAGE_OVERRIDE_EPREFIX="${portage_dir}"

if [[ "${skip_sync}" -eq 0 && ( ! -d "${repo_dir}" || -e "${sync_pending}" ) ]]; then
    if [[ -d "${repo_dir}/.git" ]]; then
        repo_status="$(git -C "${repo_dir}" status --porcelain --untracked-files=normal --ignored)"
        if [[ -n "${repo_status}" ]]; then
            printf 'Cannot retry sync: %s has local changes.\n' "${repo_dir}" >&2
            exit 1
        fi
    fi
    mkdir --parents -- "$(dirname -- "${sync_pending}")" "$(dirname -- "${key_file}")"
    touch -- "${sync_pending}"
    if ! "${VIRTUAL_ENV}/bin/python" -c 'import gemato.openpgp' 2>/dev/null; then
        "${VIRTUAL_ENV}/bin/python" -m pip install 'gemato>=14.5'
    fi
    if [[ ! -f "${key_file}" ]]; then
        curl --fail --location --output "${key_file}.tmp" https://qa-reports.gentoo.org/output/service-keys.gpg
        mv --force -- "${key_file}.tmp" "${key_file}"
    fi
    emerge --sync gentoo
    rm --force -- "${sync_pending}"
fi

# Clean staging root so VDB and payload reflect only this single build
rm --recursive --force -- "${target_dir}"
mkdir --parents -- "${target_dir}"

# Build for Debian's / prefix while staging merged files into target_dir
emerge \
    --prefix=/ \
    --root="${target_dir}" \
    --config-root="${portage_dir}" \
    --package-moves=n \
    --nodeps \
    --oneshot \
    --verbose \
    -- "${package_atom}"
