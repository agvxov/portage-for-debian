#!/bin/bash
set -o errexit
set -o nounset
set -o pipefail

base_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
control_generator="${base_dir}/tool/make-deb-control-file.pl"
contents_stager="${base_dir}/tool/stage-portage-contents.pl"
staging_base_dir="${base_dir}/out"
deb_output_dir="${base_dir}/out/PACKAGE"
maintainer='anon <anon@localhost>'

fail_step() {
	printf '[FAIL] convert step "%s" failed (exit %s)\n' "$1" "$2" >&2
	exit "$2"
}

usage() {
	printf 'Usage: %s [options] <portage-output-path>\n' "$(basename -- "$0")"
	printf '\nConvert a staged Portage installation into a Debian package.\n'
	printf '\nArguments:\n'
	printf '  <portage-output-path>  Staging directory under out/ (e.g. out/app-text/tree)\n'
	printf '\nOptions:\n'
	printf '  --iteration <n>        Build iteration integer >= 1 (default: 1)\n'
	printf '  -h, --help             Show this help and exit\n'
}

iteration=1
raw_package_path=''
while [[ $# -gt 0 ]]; do
	case "$1" in
		-h|--help)
			usage
			exit 0
			;;
		--iteration)
			if [[ $# -lt 2 || ! "$2" =~ ^[1-9][0-9]*$ ]]; then
				printf 'Invalid --iteration value (must be integer >= 1)\n\n' >&2
				usage >&2
				exit 1
			fi
			iteration="$2"
			shift 2
			;;
		--iteration=*)
			iteration_value="${1#--iteration=}"
			if [[ ! "${iteration_value}" =~ ^[1-9][0-9]*$ ]]; then
				printf 'Invalid --iteration value (must be integer >= 1)\n\n' >&2
				usage >&2
				exit 1
			fi
			iteration="${iteration_value}"
			shift
			;;
		--)
			shift
			if [[ $# -eq 1 && -z "${raw_package_path}" ]]; then
				raw_package_path="$1"
				shift
			else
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
			if [[ -n "${raw_package_path}" ]]; then
				usage >&2
				exit 1
			fi
			raw_package_path="$1"
			shift
			;;
	esac
done

if [[ -z "${raw_package_path}" ]]; then
	usage >&2
	exit 1
fi

if [[ "${raw_package_path}" == /* ]]; then
	package_path="${raw_package_path}"
else
	package_path="${base_dir}/${raw_package_path}"
fi

if ! package_dir="$(realpath --canonicalize-existing -- "${package_path}")"; then
	printf 'Package path does not exist: %s\n' "${package_path}" >&2
	exit 1
fi
mkdir --parents -- "${staging_base_dir}" "${deb_output_dir}"
staging_base_dir="$(realpath --canonicalize-existing -- "${staging_base_dir}")"
deb_output_dir="$(realpath --canonicalize-existing -- "${deb_output_dir}")"

if [[ "${package_dir}" != "${staging_base_dir}/"* || "${package_dir}" == "${deb_output_dir}" || "${package_dir}" == "${deb_output_dir}/"* || ! -d "${package_dir}" ]]; then
	printf 'Package path must be a staging directory under %s: %s\n' "${staging_base_dir}" "${package_dir}" >&2
	exit 1
fi
if [[ ! -f "${control_generator}" ]]; then
	printf 'Control metadata generator not found: %s\n' "${control_generator}" >&2
	exit 1
fi
if [[ ! -f "${contents_stager}" ]]; then
	printf 'VDB contents stager not found: %s\n' "${contents_stager}" >&2
	exit 1
fi
if ! command -v fpm >/dev/null 2>&1; then
	printf 'Required command not found: fpm\n' >&2
	exit 1
fi

control_output="$(perl "${control_generator}" --iteration "${iteration}" "${package_dir}")" \
    || fail_step 'generate control metadata' "$?"

package_name=''
version=''
architecture=''
license=''
homepage=''
description=''
while IFS= read -r control_line; do
	case "${control_line}" in
		'Package: '*) package_name="${control_line#Package: }" ;;
		'Version: '*) version="${control_line#Version: }" ;;
		'Architecture: '*) architecture="${control_line#Architecture: }" ;;
		'License: '*) license="${control_line#License: }" ;;
		'Homepage: '*) homepage="${control_line#Homepage: }" ;;
		'Description: '*) description="${control_line#Description: }" ;;
	esac
done <<< "${control_output}"

if [[ -z "${package_name}" || -z "${version}" || -z "${architecture}" || -z "${description}" ]]; then
	printf 'Control metadata generator returned incomplete package metadata:\n%s\n' "${control_output}" >&2
	exit 1
fi

clean_payload_dir="$(mktemp --directory --tmpdir="${staging_base_dir}" .deb-payload-XXXXXX)"
chmod 0755 -- "${clean_payload_dir}"
cleanup_payload() {
	rm --recursive --force -- "${clean_payload_dir}"
}
trap cleanup_payload EXIT

perl "${contents_stager}" "${package_dir}" "${clean_payload_dir}" \
    || fail_step 'stage payload from VDB CONTENTS' "$?"

package_file="${deb_output_dir}/${package_name}_${version}_${architecture}.deb"

fpm_args=(
	--force
	--input-type dir
	--output-type deb
	--name "${package_name}"
	--version "${version}"
	--architecture "${architecture}"
	--maintainer "${maintainer}"
	--description "${description}"
	--chdir "${clean_payload_dir}"
	--package "${package_file}"
)
if [[ -n "${license}" ]]; then
	fpm_args+=( --license "${license}" )
fi
if [[ -n "${homepage}" ]]; then
	fpm_args+=( --url "${homepage}" )
fi

fpm "${fpm_args[@]}" . || fail_step 'build .deb with fpm' "$?"

printf 'Created Debian package: %s\n' "${package_file}"
