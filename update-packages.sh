#!/bin/bash
set -o errexit
set -o nounset
set -o pipefail

base_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
portage_dir="${base_dir}/portage"
venv_dir="${portage_dir}/venv"
planner_script="${base_dir}/tool/plan-overlay-updates.py"
install_script="${base_dir}/install-portage-package.sh"
convert_script="${base_dir}/convert-portage-package-installation-to-debian-package.sh"
publish_script="${base_dir}/add-debian-package-to-aptly.sh"
aptly_bin="${base_dir}/tool/aptly"
state_file="${base_dir}/aptly/build-state.tsv"
lock_file="${portage_dir}/var/lock/update-packages.lock"

export VIRTUAL_ENV="${venv_dir}"
export PATH="${venv_dir}/bin:${portage_dir}/source/bin:${PATH}"

usage() {
    printf 'Usage: %s [options]\n' "$(basename -- "$0")"
    printf '\nSynchronize the configured Portage overlay, build only new or updated packages,\n'
    printf 'convert them to Debian packages, and publish them in a single Aptly batch.\n'
    printf '\nOptions:\n'
    printf '  --overlay <name>     Target overlay repository name (default: auto-detect)\n'
    printf '  --sync-gentoo        Synchronize the upstream gentoo repository before planning\n'
    printf '  --no-sync            Skip all repository synchronization steps\n'
    printf '  --dry-run            Show planned package actions without building or publishing\n'
    printf '  --force-rebuild      Rebuild and increment iteration for all visible overlay packages\n'
    printf '  -h, --help           Show this help message and exit\n'
}

overlay_name=''
sync_gentoo=0
no_sync=0
dry_run=0
force_rebuild=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --overlay)
            if [[ $# -lt 2 || -z "$2" ]]; then
                printf 'Missing repository name for --overlay\n\n' >&2
                usage >&2
                exit 1
            fi
            overlay_name="$2"
            shift 2
            ;;
        --overlay=*)
            overlay_name="${1#--overlay=}"
            shift
            ;;
        --sync-gentoo)
            sync_gentoo=1
            shift
            ;;
        --no-sync)
            no_sync=1
            shift
            ;;
        --dry-run)
            dry_run=1
            shift
            ;;
        --force-rebuild)
            force_rebuild=1
            shift
            ;;
        *)
            printf 'Unknown option: %s\n\n' "$1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

if [[ ! -x "${venv_dir}/bin/python" ]]; then
    printf 'Portage virtualenv not initialized; run ./bootstrap.sh first.\n' >&2
    exit 1
fi
if [[ ! -e "${venv_dir}/bin/gtar" ]]; then
    perl "${base_dir}/tool/alias-symlinker.pl" "${venv_dir}/bin"
fi
if ! "${aptly_bin}" repo show portage >/dev/null 2>&1; then
    "${base_dir}/tool/init-aptly.sh"
fi

mkdir --parents -- "$(dirname -- "${lock_file}")" "${portage_dir}/etc"
touch -- "${portage_dir}/etc/gitconfig"
export GIT_CONFIG_SYSTEM="${portage_dir}/etc/gitconfig"
export PORTAGE_CONFIGROOT="${portage_dir}"
export PORTAGE_OVERRIDE_EPREFIX="${portage_dir}"

exec 9>"${lock_file}"
if ! flock --nonblock 9; then
    printf 'Another update-packages.sh instance is currently running (lock: %s).\n' "${lock_file}" >&2
    exit 1
fi

run_stage() {
    # run_stage <log-file> <stage-name> <command> [args...]
    # Streams output to the terminal and appends it to the log. Returns the command's status.
    local log_file="$1" stage_name="$2"
    shift 2
    printf '\n--- stage: %s ---\n' "${stage_name}" | tee -a -- "${log_file}"
    "$@" 2>&1 | tee -a -- "${log_file}"
}

report_failure() {
    # report_failure <cpv> <repo> <stage-name> <log-file>
    local cpv="$1" repo_name="$2" stage_name="$3" log_file="$4"
    printf '[FAIL] %s::%s: stage "%s" failed\n' "${cpv}" "${repo_name}" "${stage_name}" >&2
    printf '       full log: %s\n' "${log_file}" >&2
    printf '       last lines:\n' >&2
    tail --lines=15 -- "${log_file}" | sed 's/^/         | /' >&2
}

install_deb_packages() {
    local -a specs=("$@")

    if [[ "${dry_run}" -eq 1 || ${#specs[@]} -eq 0 ]]; then
        return 0
    fi
    if [[ "${EUID}" -ne 0 ]]; then
        printf '[WARN] Not root; skipping host install of: %s\n' "${specs[*]}" >&2
        return 0
    fi

    printf '\n=== Installing %d package(s) on host ===\n' "${#specs[@]}"
    if ! apt-get update -qq; then
        printf '[WARN] apt-get update failed; host install skipped.\n' >&2
        return 0
    fi
    if ! DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${specs[@]}"; then
        printf '[WARN] apt-get install failed for: %s\n' "${specs[*]}" >&2
    fi
}

ensure_gentoo_repository() {
    local gentoo_dir="${portage_dir}/var/db/repos/gentoo"
    local sync_pending="${portage_dir}/var/db/repos/.gentoo-sync-pending"
    local key_file="${portage_dir}/var/cache/gentoo-service-keys.gpg"

    if [[ "${no_sync}" -eq 1 ]]; then
        if [[ ! -d "${gentoo_dir}" ]]; then
            printf 'Gentoo repository missing at %s and --no-sync was specified.\n' "${gentoo_dir}" >&2
            exit 1
        fi
        return 0
    fi

    if [[ ! -d "${gentoo_dir}" || -e "${sync_pending}" || "${sync_gentoo}" -eq 1 ]]; then
        mkdir --parents -- "$(dirname -- "${sync_pending}")" "$(dirname -- "${key_file}")"
        touch -- "${sync_pending}"
        if ! "${venv_dir}/bin/python" -c 'import gemato.openpgp' 2>/dev/null; then
            "${venv_dir}/bin/python" -m pip install 'gemato>=14.5'
        fi
        if [[ ! -f "${key_file}" ]]; then
            curl --fail --location --output "${key_file}.tmp" https://qa-reports.gentoo.org/output/service-keys.gpg
            mv --force -- "${key_file}.tmp" "${key_file}"
        fi
        emerge --sync gentoo
        rm --force -- "${sync_pending}"
    fi
}

ensure_gentoo_repository

query_args=( --portage-dir "${portage_dir}" --query-overlay-info )
if [[ -n "${overlay_name}" ]]; then
    query_args+=( --overlay "${overlay_name}" )
fi
overlay_info="$("${venv_dir}/bin/python" "${planner_script}" "${query_args[@]}")"
IFS=$'\t' read -r resolved_overlay_name overlay_location overlay_sync_type overlay_auto_sync <<< "${overlay_info}"

if [[ -n "${overlay_sync_type}" && "${overlay_sync_type}" != 'none' ]]; then
    if [[ "${no_sync}" -eq 0 && "${overlay_auto_sync}" != 'no' && "${overlay_auto_sync}" != 'false' ]]; then
        printf 'Synchronizing overlay repository: %s (%s)\n' "${resolved_overlay_name}" "${overlay_sync_type}"
        emerge --sync "${resolved_overlay_name}"
    elif [[ ! -d "${overlay_location}" ]]; then
        printf 'Overlay directory does not exist and sync is disabled: %s\n' "${overlay_location}" >&2
        exit 1
    fi
elif [[ ! -d "${overlay_location}" ]]; then
    mkdir --parents -- "${overlay_location}/profiles" "${overlay_location}/metadata"
    printf '%s\n' "${resolved_overlay_name}" > "${overlay_location}/profiles/repo_name"
    printf 'masters = gentoo\nthin-manifests = true\n' > "${overlay_location}/metadata/layout.conf"
fi

plan_args=(
    --portage-dir "${portage_dir}"
    --overlay "${resolved_overlay_name}"
    --state-file "${state_file}"
    --aptly-bin "${aptly_bin}"
    --aptly-repo portage
)
if [[ "${force_rebuild}" -eq 1 ]]; then
    plan_args+=( --force-rebuild )
fi

plan_output="$("${venv_dir}/bin/python" "${planner_script}" "${plan_args[@]}")"

examined_count=0
skip_count=0
declare -a build_queue=()
declare -a skip_specs=()

if [[ -n "${plan_output}" ]]; then
    while IFS=$'\t' read -r action cpv slot repo_name deb_package deb_version deb_arch iteration fingerprint reason; do
        [[ -z "${action}" ]] && continue
        examined_count=$((examined_count + 1))
        if [[ "${action}" == 'skip' ]]; then
            skip_count=$((skip_count + 1))
            skip_specs+=("${deb_package}=${deb_version}")
            printf '[SKIP] %s::%s -> %s_%s_%s.deb (%s)\n' \
                "${cpv}" "${repo_name}" "${deb_package}" "${deb_version}" "${deb_arch}" "${reason}"
        elif [[ "${action}" == 'build' ]]; then
            build_queue+=("${cpv}"$'\t'"${slot}"$'\t'"${repo_name}"$'\t'"${deb_package}"$'\t'"${deb_version}"$'\t'"${deb_arch}"$'\t'"${iteration}"$'\t'"${fingerprint}"$'\t'"${reason}")
            printf '[PLAN] %s::%s -> %s_%s_%s.deb (%s)\n' \
                "${cpv}" "${repo_name}" "${deb_package}" "${deb_version}" "${deb_arch}" "${reason}"
        fi
    done <<< "${plan_output}"
fi

if [[ ${#build_queue[@]} -eq 0 ]]; then
    printf 'Overlay '\''%s'\'': %d examined, %d up-to-date, 0 to build.\n' \
        "${resolved_overlay_name}" "${examined_count}" "${skip_count}"
    install_deb_packages "${skip_specs[@]}"
    exit 0
fi

if [[ "${dry_run}" -eq 1 ]]; then
    printf 'Dry run complete for overlay '\''%s'\'': %d examined, %d up-to-date, %d would be built.\n' \
        "${resolved_overlay_name}" "${examined_count}" "${skip_count}" "${#build_queue[@]}"
    exit 0
fi

install_deb_packages "${skip_specs[@]}"

completed_entries_file="$(mktemp --tmpdir="${portage_dir}/var/tmp" .completed-builds-XXXXXX)"
cleanup_temp_files() {
    rm --force -- "${completed_entries_file}"
}
trap cleanup_temp_files EXIT

declare -a built_deb_files=()
declare -a built_specs=()
declare -a failed_atoms=()
log_dir="${base_dir}/out/logs"
mkdir --parents -- "${log_dir}"

for queue_item in "${build_queue[@]}"; do
    IFS=$'\t' read -r cpv slot repo_name deb_package deb_version deb_arch iteration fingerprint reason <<< "${queue_item}"

    package_cp="$("${venv_dir}/bin/python" -c '
import sys
sys.path.insert(0, sys.argv[1])
from portage.versions import cpv_getkey
print(cpv_getkey(sys.argv[2]))
' "${portage_dir}/source/lib" "${cpv}")"

    expected_deb="${base_dir}/out/PACKAGE/${deb_package}_${deb_version}_${deb_arch}.deb"
    staging_dir="${base_dir}/out/${package_cp}"

    printf '\n=== Building %s::%s (iteration %s, reason: %s) ===\n' \
        "${cpv}" "${repo_name}" "${iteration}" "${reason}"

    log_file="${log_dir}/${cpv//\//_}.log"
    : > "${log_file}"
    failed_stage=''
    if ! run_stage "${log_file}" 'build (emerge)' "${install_script}" --no-sync "=${cpv}::${repo_name}"; then
        failed_stage='build (emerge)'
    elif ! run_stage "${log_file}" 'convert' "${convert_script}" --iteration "${iteration}" "out/${package_cp}"; then
        failed_stage='convert'
    elif [[ ! -f "${expected_deb}" ]]; then
        failed_stage='convert (no .deb produced)'
    fi

    if [[ -z "${failed_stage}" ]]; then
        built_deb_files+=("${expected_deb}")
        built_specs+=("${deb_package}=${deb_version}")
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
            "${deb_package}" "${deb_version}" "${deb_arch}" "${cpv}" "${slot}" "${fingerprint}" \
            >> "${completed_entries_file}"
        rm --recursive --force -- "${staging_dir}"
    else
        report_failure "${cpv}" "${repo_name}" "${failed_stage}" "${log_file}"
        failed_atoms+=("${cpv}::${repo_name} (stage: ${failed_stage}, log: ${log_file})")
    fi
done

if [[ ${#built_deb_files[@]} -gt 0 ]]; then
    printf '\n=== Publishing %d Debian package(s) to Aptly ===\n' "${#built_deb_files[@]}"
    publish_log="${log_dir}/publish.log"
    : > "${publish_log}"
    if run_stage "${publish_log}" 'publish (aptly)' "${publish_script}" "${built_deb_files[@]}"; then
        "${venv_dir}/bin/python" "${planner_script}" \
            --state-file "${state_file}" \
            --record-state \
            --entries-file "${completed_entries_file}"
        install_deb_packages "${skip_specs[@]}" "${built_specs[@]}"
    else
        printf '[FAIL] publish stage failed; %d built package(s) were not recorded as published.\n' \
            "${#built_deb_files[@]}" >&2
        printf '       full log: %s\n' "${publish_log}" >&2
        failed_atoms+=("publish (aptly) for ${#built_deb_files[@]} package(s) (stage: publish, log: ${publish_log})")
    fi
fi

printf '\nSummary for overlay '\''%s'\'': %d examined, %d published, %d up-to-date, %d failed.\n' \
    "${resolved_overlay_name}" "${examined_count}" "${#built_deb_files[@]}" "${skip_count}" "${#failed_atoms[@]}"

if [[ ${#failed_atoms[@]} -gt 0 ]]; then
    printf 'Failed packages:\n' >&2
    printf '  %s\n' "${failed_atoms[@]}" >&2
    exit 1
fi
