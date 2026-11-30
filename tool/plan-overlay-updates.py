#!/usr/bin/env python3
import grp
import hashlib
import os
import pwd
import re
import subprocess
import sys


def usage():
    print("Usage: plan-overlay-updates.py [options]")
    print("")
    print("Inspect the configured Portage overlay and compute incremental Debian build actions.")
    print("")
    print("Options:")
    print("  --portage-dir <dir>       Path to project Portage directory (default: ./portage)")
    print("  --overlay <name>          Target overlay repository name (default: auto-detect)")
    print("  --query-overlay-info      Print overlay metadata (<name>\\t<location>\\t<sync_type>\\t<auto_sync>)")
    print("  --state-file <path>       Path to build-fingerprint manifest TSV")
    print("  --aptly-bin <path>        Path to aptly wrapper executable")
    print("  --aptly-repo <name>       Aptly local repository name (default: portage)")
    print("  --force-rebuild           Schedule rebuild for all visible overlay packages")
    print("  --record-state            Merge completed build entries into --state-file")
    print("  --entries-file <path>     TSV file of completed builds for --record-state")
    print("  -h, --help                Show this help message and exit")


def normalize_debian_package_name(category, package_name, raw_slot):
    base_name = re.sub(r"[^a-z0-9+.-]", "-", f"{category}-{package_name}".lower())
    base_name = re.sub(r"^-+", "pkg-", base_name)

    main_slot = (raw_slot or "0").split("/", 1)[0].strip()
    if main_slot and main_slot != "0":
        sanitized_slot = re.sub(r"[^a-z0-9+.-]", "-", main_slot.lower()).strip("-")
        if sanitized_slot:
            base_name = f"{base_name}-slot-{sanitized_slot}"

    return base_name


def normalize_debian_version_prefix(gentoo_pvr):
    revision_match = re.search(r"-r([0-9]+)$", gentoo_pvr)
    if revision_match:
        upstream_pv = gentoo_pvr[: revision_match.start()]
        gentoo_pr = int(revision_match.group(1))
    else:
        upstream_pv = gentoo_pvr
        gentoo_pr = 0

    upstream_pv = re.sub(r"_(alpha|beta|pre|rc)([0-9]*)", r"~\1\2", upstream_pv)
    upstream_pv = re.sub(r"_p([0-9]*)", r"+p\1", upstream_pv)
    upstream_pv = upstream_pv.replace("_", ".")
    return f"{upstream_pv}-r{gentoo_pr}."


def derive_debian_architecture(chost_value):
    normalized_triplet = re.sub(r"^([^-]+)-pc-(.+)$", r"\1-\2", chost_value)
    completed = subprocess.run(
        ["dpkg-architecture", f"-t{normalized_triplet}", "-qDEB_HOST_ARCH"],
        capture_output=True,
        encoding="utf-8",
        check=True,
    )
    architecture = completed.stdout.strip()
    if not architecture:
        raise RuntimeError(f"dpkg-architecture returned empty result for CHOST '{chost_value}'")
    return architecture


def sha256_file_digest(file_path):
    hasher = hashlib.sha256()
    with open(file_path, "rb") as binary_handle:
        while True:
            chunk = binary_handle.read(65536)
            if not chunk:
                break
            hasher.update(chunk)
    return hasher.hexdigest()


def load_portage_environment(portage_dir, sync_mode=False):
    abs_portage_dir = os.path.abspath(portage_dir)
    os.environ["PORTAGE_OVERRIDE_EPREFIX"] = abs_portage_dir
    os.environ["PORTAGE_CONFIGROOT"] = abs_portage_dir
    os.environ.setdefault("PORTAGE_USERNAME", pwd.getpwuid(os.getuid()).pw_name)
    os.environ.setdefault("PORTAGE_GRPNAME", grp.getgrgid(os.getgid()).gr_name)

    portage_lib_dir = os.path.join(abs_portage_dir, "source", "lib")
    if portage_lib_dir not in sys.path:
        sys.path.insert(0, portage_lib_dir)

    import portage

    portage._internal_caller = True
    portage._sync_mode = bool(sync_mode)
    trees = portage.create_trees(
        config_root=abs_portage_dir,
        target_root="/",
        eprefix="/",
    )
    target_tree = trees[trees._target_eroot]
    settings = target_tree["vartree"].settings
    portdb = target_tree["porttree"].dbapi
    return portage, settings, portdb


def select_overlay_repository(settings, requested_overlay_name):
    repositories = settings.repositories
    main_repo = repositories.mainRepo()
    main_repo_name = main_repo.name if main_repo is not None else "gentoo"

    if requested_overlay_name:
        if requested_overlay_name not in repositories.prepos:
            raise RuntimeError(
                f"Configured overlay '{requested_overlay_name}' not found in repos.conf"
            )
        return repositories[requested_overlay_name]

    candidate_names = [
        repo_name
        for repo_name in repositories.prepos
        if repo_name not in ("DEFAULT", main_repo_name)
    ]
    if not candidate_names:
        raise RuntimeError(
            "No overlay repository configured under portage/etc/portage/repos.conf/"
        )
    if len(candidate_names) == 1:
        return repositories[candidate_names[0]]
    if "overlay" in candidate_names:
        return repositories["overlay"]

    joined_names = ", ".join(sorted(candidate_names))
    raise RuntimeError(
        f"Multiple overlays configured ({joined_names}); pass --overlay <name>"
    )


def extract_src_uri_filenames(raw_src_uri):
    tokens = raw_src_uri.split()
    filenames = set()
    index = 0
    while index < len(tokens):
        token = tokens[index]
        if token in ("(", ")") or token.endswith("?"):
            index += 1
            continue
        if index + 2 < len(tokens) and tokens[index + 1] == "->":
            filenames.add(tokens[index + 2])
            index += 3
            continue
        if "://" in token:
            basename = token.rstrip("/").rsplit("/", 1)[-1]
            if basename:
                filenames.add(basename)
        index += 1
    return filenames


def compute_package_fingerprint(
    portage_module,
    settings,
    portdb,
    overlay_repo,
    main_repo_location,
    cpv,
    inherited_str,
    iuse_str,
    src_uri_str,
):
    ebuild_path, _repo_location = portdb.findname2(cpv, mytree=overlay_repo.location)
    if not ebuild_path or not os.path.isfile(ebuild_path):
        raise RuntimeError(f"Ebuild file not found for {cpv} in {overlay_repo.name}")

    package_dir = os.path.dirname(ebuild_path)
    fingerprint_records = [
        f"cpv={cpv}",
        f"ebuild_sha256={sha256_file_digest(ebuild_path)}",
    ]

    files_dir = os.path.join(package_dir, "files")
    if os.path.isdir(files_dir):
        aux_files = sorted(
            os.path.relpath(os.path.join(walk_root, filename), files_dir)
            for walk_root, _dirs, filenames in os.walk(files_dir)
            for filename in filenames
        )
        for rel_aux_path in aux_files:
            full_aux_path = os.path.join(files_dir, rel_aux_path)
            if os.path.isfile(full_aux_path):
                fingerprint_records.append(
                    f"files/{rel_aux_path}={sha256_file_digest(full_aux_path)}"
                )

    manifest_path = os.path.join(package_dir, "Manifest")
    if os.path.isfile(manifest_path):
        referenced_distfiles = extract_src_uri_filenames(src_uri_str)
        dist_lines = sorted(
            line.strip()
            for line in open(manifest_path, encoding="utf-8")
            if line.startswith("DIST ")
            and (
                not referenced_distfiles
                or (len(line.split()) >= 2 and line.split()[1] in referenced_distfiles)
            )
        )
        fingerprint_records.extend([f"manifest:{dist_line}" for dist_line in dist_lines])

    eclass_map = overlay_repo.eclass_db.eclasses
    gentoo_prefix = os.path.realpath(main_repo_location).rstrip(os.sep) + os.sep if main_repo_location else ""
    for eclass_name in sorted(set(inherited_str.split())):
        eclass_entry = eclass_map.get(eclass_name)
        if eclass_entry is None:
            continue
        eclass_real_path = os.path.realpath(eclass_entry.location)
        if gentoo_prefix and eclass_real_path.startswith(gentoo_prefix):
            continue
        if os.path.isfile(eclass_real_path):
            fingerprint_records.append(
                f"eclass:{eclass_name}={sha256_file_digest(eclass_real_path)}"
            )

    package_config = portage_module.config(clone=settings)
    package_config.setcpv(cpv, mydb=portdb)
    declared_iuse = {flag.lstrip("+-") for flag in iuse_str.split() if flag.lstrip("+-")}
    active_use = {flag for flag in package_config.get("PORTAGE_USE", "").split() if flag}
    effective_use = sorted(active_use & declared_iuse)

    for build_var in ("CHOST", "CC", "CXX", "CFLAGS", "CXXFLAGS", "LDFLAGS"):
        normalized_val = " ".join(package_config.get(build_var, "").split())
        fingerprint_records.append(f"env:{build_var}={normalized_val}")
    fingerprint_records.append(f"effective_use={' '.join(effective_use)}")

    digest = hashlib.sha256("\n".join(fingerprint_records).encode("utf-8")).hexdigest()
    return digest, package_config.get("CHOST", "")


def query_aptly_published_packages(aptly_bin, aptly_repo):
    completed = subprocess.run(
        [
            aptly_bin,
            "repo",
            "search",
            "--format={{.Package}}\t{{.Version}}\t{{.Architecture}}",
            aptly_repo,
        ],
        capture_output=True,
        encoding="utf-8",
    )
    if completed.returncode != 0:
        combined_output = f"{completed.stdout}\n{completed.stderr}"
        if "no results" in combined_output.lower():
            return {}
        raise RuntimeError(
            f"Failed to query Aptly repository '{aptly_repo}': {combined_output.strip()}"
        )

    published = {}
    for raw_line in completed.stdout.splitlines():
        stripped_line = raw_line.strip()
        if not stripped_line:
            continue
        parts = stripped_line.split("\t")
        if len(parts) != 3:
            continue
        deb_package, deb_version, deb_arch = parts
        published.setdefault((deb_package, deb_arch), set()).add(deb_version)
    return published


def load_build_state_manifest(state_file_path):
    if not state_file_path or not os.path.isfile(state_file_path):
        return {}

    records = {}
    for raw_line in open(state_file_path, encoding="utf-8"):
        stripped_line = raw_line.rstrip("\r\n")
        if not stripped_line or stripped_line.startswith("#"):
            continue
        columns = stripped_line.split("\t")
        if len(columns) < 6:
            continue
        deb_package, deb_version, deb_arch, cpv, slot, fingerprint = columns[:6]
        records[(deb_package, deb_arch)] = {
            "deb_package": deb_package,
            "deb_version": deb_version,
            "deb_arch": deb_arch,
            "cpv": cpv,
            "slot": slot,
            "fingerprint": fingerprint,
        }
    return records


def record_build_state_entries(state_file_path, entries_file_path):
    records = load_build_state_manifest(state_file_path)
    for raw_line in open(entries_file_path, encoding="utf-8"):
        stripped_line = raw_line.rstrip("\r\n")
        if not stripped_line or stripped_line.startswith("#"):
            continue
        columns = stripped_line.split("\t")
        if len(columns) < 6:
            raise RuntimeError(f"Malformed build state update line: {stripped_line}")
        deb_package, deb_version, deb_arch, cpv, slot, fingerprint = columns[:6]
        records[(deb_package, deb_arch)] = {
            "deb_package": deb_package,
            "deb_version": deb_version,
            "deb_arch": deb_arch,
            "cpv": cpv,
            "slot": slot,
            "fingerprint": fingerprint,
        }

    state_parent = os.path.dirname(os.path.abspath(state_file_path))
    os.makedirs(state_parent, exist_ok=True)
    temp_state_path = f"{state_file_path}.tmp"
    sorted_keys = sorted(records.keys())
    with open(temp_state_path, "w", encoding="utf-8") as out_handle:
        out_handle.write("# deb_package\tdeb_version\tdeb_arch\tcpv\tslot\tfingerprint\n")
        for key in sorted_keys:
            entry = records[key]
            out_handle.write(
                f"{entry['deb_package']}\t{entry['deb_version']}\t{entry['deb_arch']}\t"
                f"{entry['cpv']}\t{entry['slot']}\t{entry['fingerprint']}\n"
            )
    os.replace(temp_state_path, state_file_path)


def plan_overlay_updates(
    portage_dir,
    requested_overlay_name,
    state_file_path,
    aptly_bin,
    aptly_repo,
    force_rebuild,
):
    portage_module, settings, portdb = load_portage_environment(portage_dir)
    from portage.dep import Atom
    from portage.versions import best, catsplit, pkgsplit

    overlay_repo = select_overlay_repository(settings, requested_overlay_name)
    if not os.path.isdir(overlay_repo.location):
        return

    main_repo = settings.repositories.mainRepo()
    main_repo_location = main_repo.location if main_repo is not None else ""

    aptly_packages = query_aptly_published_packages(aptly_bin, aptly_repo)
    build_state = load_build_state_manifest(state_file_path)
    arch_cache = {}

    overlay_cps = sorted(portdb.cp_all(trees=[overlay_repo.location]))
    for cp in overlay_cps:
        visible_cpvs = [
            candidate_cpv
            for candidate_cpv in portdb.xmatch(
                "match-visible", Atom(f"{cp}::{overlay_repo.name}", allow_repo=True)
            )
            if portdb.findname2(candidate_cpv, mytree=overlay_repo.location)[0]
        ]
        if not visible_cpvs:
            continue

        cpvs_by_slot = {}
        aux_metadata_by_cpv = {}
        for candidate_cpv in visible_cpvs:
            raw_slot, inherited_str, iuse_str, src_uri_str = portdb.aux_get(
                candidate_cpv,
                ["SLOT", "INHERITED", "IUSE", "SRC_URI"],
                myrepo=overlay_repo.name,
            )
            main_slot = (raw_slot or "0").split("/", 1)[0].strip() or "0"
            cpvs_by_slot.setdefault(main_slot, []).append(candidate_cpv)
            aux_metadata_by_cpv[candidate_cpv] = (
                raw_slot,
                main_slot,
                inherited_str,
                iuse_str,
                src_uri_str,
            )

        for main_slot in sorted(cpvs_by_slot.keys()):
            selected_cpv = best(cpvs_by_slot[main_slot])
            raw_slot, _slot, inherited_str, iuse_str, src_uri_str = aux_metadata_by_cpv[
                selected_cpv
            ]
            category, pf = catsplit(selected_cpv)
            split_pf = pkgsplit(pf)
            if not split_pf:
                raise RuntimeError(f"Unable to parse package version from '{selected_cpv}'")
            package_name, pv, pr = split_pf
            gentoo_pvr = pv if pr == "r0" else f"{pv}-{pr}"

            fingerprint, chost_value = compute_package_fingerprint(
                portage_module,
                settings,
                portdb,
                overlay_repo,
                main_repo_location,
                selected_cpv,
                inherited_str,
                iuse_str,
                src_uri_str,
            )
            if not chost_value:
                chost_value = settings.get("CHOST", "")
            if chost_value not in arch_cache:
                arch_cache[chost_value] = derive_debian_architecture(chost_value)
            deb_arch = arch_cache[chost_value]

            deb_package = normalize_debian_package_name(category, package_name, raw_slot)
            version_prefix = normalize_debian_version_prefix(gentoo_pvr)
            published_versions = aptly_packages.get((deb_package, deb_arch), set())

            matching_iterations = [
                int(ver[len(version_prefix) :])
                for ver in published_versions
                if ver.startswith(version_prefix) and ver[len(version_prefix) :].isdigit()
            ]
            max_aptly_iteration = max(matching_iterations) if matching_iterations else 0
            state_record = build_state.get((deb_package, deb_arch))

            if max_aptly_iteration == 0:
                iteration = 1
                action = "build"
                reason = "new-package" if not published_versions else "version-update"
            else:
                latest_published_version = f"{version_prefix}{max_aptly_iteration}"
                if force_rebuild:
                    iteration = max_aptly_iteration + 1
                    action = "build"
                    reason = "forced-rebuild"
                elif (
                    state_record is not None
                    and state_record["deb_version"] == latest_published_version
                    and state_record["fingerprint"] == fingerprint
                ):
                    iteration = max_aptly_iteration
                    action = "skip"
                    reason = "up-to-date"
                else:
                    iteration = max_aptly_iteration + 1
                    action = "build"
                    reason = "missing-state" if state_record is None else "input-change"

            deb_version = f"{version_prefix}{iteration}"
            print(
                f"{action}\t{selected_cpv}\t{main_slot}\t{overlay_repo.name}\t"
                f"{deb_package}\t{deb_version}\t{deb_arch}\t{iteration}\t"
                f"{fingerprint}\t{reason}"
            )


def main(argv):
    script_dir = os.path.dirname(os.path.abspath(__file__))
    project_root = os.path.dirname(script_dir)

    portage_dir = os.path.join(project_root, "portage")
    requested_overlay_name = ""
    query_overlay_info = False
    state_file_path = os.path.join(project_root, "aptly", "build-state.tsv")
    aptly_bin = os.path.join(project_root, "tool", "aptly")
    aptly_repo = "portage"
    force_rebuild = False
    record_state = False
    entries_file_path = ""

    index = 0
    while index < len(argv):
        arg = argv[index]
        if arg in ("-h", "--help"):
            usage()
            return 0
        if arg == "--portage-dir" and index + 1 < len(argv):
            portage_dir = argv[index + 1]
            index += 2
        elif arg.startswith("--portage-dir="):
            portage_dir = arg.split("=", 1)[1]
            index += 1
        elif arg == "--overlay" and index + 1 < len(argv):
            requested_overlay_name = argv[index + 1]
            index += 2
        elif arg.startswith("--overlay="):
            requested_overlay_name = arg.split("=", 1)[1]
            index += 1
        elif arg == "--query-overlay-info":
            query_overlay_info = True
            index += 1
        elif arg == "--state-file" and index + 1 < len(argv):
            state_file_path = argv[index + 1]
            index += 2
        elif arg.startswith("--state-file="):
            state_file_path = arg.split("=", 1)[1]
            index += 1
        elif arg == "--aptly-bin" and index + 1 < len(argv):
            aptly_bin = argv[index + 1]
            index += 2
        elif arg.startswith("--aptly-bin="):
            aptly_bin = arg.split("=", 1)[1]
            index += 1
        elif arg == "--aptly-repo" and index + 1 < len(argv):
            aptly_repo = argv[index + 1]
            index += 2
        elif arg.startswith("--aptly-repo="):
            aptly_repo = arg.split("=", 1)[1]
            index += 1
        elif arg == "--force-rebuild":
            force_rebuild = True
            index += 1
        elif arg == "--record-state":
            record_state = True
            index += 1
        elif arg == "--entries-file" and index + 1 < len(argv):
            entries_file_path = argv[index + 1]
            index += 2
        elif arg.startswith("--entries-file="):
            entries_file_path = arg.split("=", 1)[1]
            index += 1
        else:
            sys.stderr.write(f"Unknown or incomplete option: {arg}\n\n")
            usage()
            return 1

    try:
        if record_state:
            if not entries_file_path:
                sys.stderr.write("--record-state requires --entries-file <path>\n")
                return 1
            record_build_state_entries(state_file_path, entries_file_path)
            return 0

        if query_overlay_info:
            _portage_mod, settings, _portdb = load_portage_environment(
                portage_dir, sync_mode=True
            )
            overlay_repo = select_overlay_repository(settings, requested_overlay_name)
            repo_location = os.path.normpath(overlay_repo.location)
            sync_type = overlay_repo.sync_type or "none"
            auto_sync = overlay_repo.auto_sync or "no"
            print(f"{overlay_repo.name}\t{repo_location}\t{sync_type}\t{auto_sync}")
            return 0

        plan_overlay_updates(
            portage_dir=portage_dir,
            requested_overlay_name=requested_overlay_name,
            state_file_path=state_file_path,
            aptly_bin=aptly_bin,
            aptly_repo=aptly_repo,
            force_rebuild=force_rebuild,
        )
        return 0
    except Exception as exc:
        sys.stderr.write(f"Error: {exc}\n")
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
