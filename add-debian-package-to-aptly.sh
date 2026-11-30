#!/bin/bash
set -o errexit
set -o nounset
set -o pipefail

base_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
aptly_bin="${base_dir}/tool/aptly"
gnupghome_dir="${base_dir}/.env"
public_dir="${base_dir}/aptly/public"
repository_name='portage'
distribution='portage'

usage() {
	printf 'Usage: %s <deb-file-or-package-prefix>...\n' "$(basename -- "$0")"
	printf '\nAdd one or more Debian packages to the project Aptly repository and publish.\n'
	printf '\nArguments:\n'
	printf '  <deb-file-or-package-prefix>  A .deb file or prefix (e.g. out/PACKAGE/app-text-tree)\n'
	printf '\nOptions:\n'
	printf '  -h, --help                    Show this help and exit\n'
}

if [[ $# -eq 0 ]]; then
	usage >&2
	exit 1
fi

for arg in "$@"; do
	if [[ "${arg}" == '-h' || "${arg}" == '--help' ]]; then
		usage
		exit 0
	fi
done

shopt -s nullglob
resolved_package_files=()
for raw_spec in "$@"; do
	if [[ "${raw_spec}" == /* ]]; then
		package_path="${raw_spec}"
	else
		package_path="${base_dir}/${raw_spec}"
	fi

	if [[ -f "${package_path}" && "${package_path}" == *.deb ]]; then
		resolved_package_files+=("${package_path}")
	else
		candidate_files=()
		for candidate in "${package_path}.deb" "${package_path}"_*.deb; do
			if [[ -f "${candidate}" ]]; then
				candidate_files+=("${candidate}")
			fi
		done
		if [[ ${#candidate_files[@]} -eq 0 ]]; then
			printf 'No Debian package found for: %s\n' "${raw_spec}" >&2
			exit 1
		fi
		if [[ ${#candidate_files[@]} -ne 1 ]]; then
			printf 'Multiple Debian packages match; specify an exact .deb file:\n' >&2
			printf '  %s\n' "${candidate_files[@]}" >&2
			exit 1
		fi
		resolved_package_files+=("${candidate_files[0]}")
	fi
done

"${aptly_bin}" repo add "${repository_name}" "${resolved_package_files[@]}"
if "${aptly_bin}" publish show "${distribution}" >/dev/null 2>&1; then
	"${aptly_bin}" publish update --batch "${distribution}"
else
	"${aptly_bin}" publish repo --batch --distribution="${distribution}" "${repository_name}"
fi

if [[ -d "${gnupghome_dir}" ]]; then
	mkdir --parents -- "${public_dir}"
	GNUPGHOME="${gnupghome_dir}" gpg --batch --yes --output "${public_dir}/repo-signing-key.gpg" --export
	GNUPGHOME="${gnupghome_dir}" gpg --batch --yes --armor --output "${public_dir}/repo-signing-key.asc" --export
fi

for published_file in "${resolved_package_files[@]}"; do
	printf 'Published Debian package: %s\n' "${published_file}"
done
