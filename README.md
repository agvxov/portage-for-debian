# Portage on Debian

This project is a ready made pipeline of Portage packages to Apt packages.
You can use it to easily get access to packages in Gentoo Overlays on Debian/Ubuntu.

You will have to set it up on a Debian derivative,
which will be responsible for compilling,
repackaging and distribution.

## Layout

```
/
├── bootstrap.sh                                              : initialize everything required; sudo might be needed
├── update-packages.sh                                        : scoop portage into apt in one step
├── install-portage-package.sh                                : compile a Portage atom into out/<category>/<pkg>
├── convert-portage-package-installation-to-debian-package.sh : convert a staged VDB into a .deb under out/PACKAGE/
├── add-debian-package-to-aptly.sh                            : publish packages with Aptly
├── lighttpd.conf                                             : server config for Aptly
├── aptly/                                                    : Aptly artifacts
├── out/                                                      : project specific artifacts
├── portage/                                                  : isolated Portage instance
└── tool/                                                     : internal helpers
```

## 1. Bootstrap

Run once on a Debian/Ubuntu build host:

```sh
./bootstrap.sh
```

## 2. Configure Your Overlay

Overlay configuration lives in `portage/etc/portage/repos.conf/overlay.conf`:

* **Local overlay (default):** place ebuilds under `portage/var/db/repos/overlay/<category>/<pn>/`.
* **Remote Git overlay:** set `auto-sync = yes`, `sync-type = git`, and `sync-uri = <git-url>` in `portage/etc/portage/repos.conf/overlay.conf` (ensure the section header matches the overlay's `profiles/repo_name`).

Adjust compiler flags or `USE` flags in `portage/etc/portage/make.conf` as needed.

## 3. Routine Admin Workflow

Run a single command to synchronize the overlay,
compile **only** new or modified packages,
convert them to `.deb`, and publish them in one signed Aptly batch:

```sh
./update-packages.sh
```

How incremental detection works:
* Resolves the highest visible `CPV` per `SLOT` in the configured overlay.
* Hashes the `.ebuild`, `files/*` patches, referenced `Manifest` `DIST` entries, inherited overlay eclasses, and effective per-package compiler/`USE` flags.
* Cross-checks Aptly and `aptly/build-state.tsv`:
  * **Unchanged & already published:** skipped with zero compilation or GPG work.
  * **New package or version bump (`-rN` / upstream):** built with iteration `1` (`<pv>-r<pr>.1`).
  * **In-place overlay/config edit without version bump:** rebuilt with incremented iteration (`<pv>-r<pr>.<k+1>`) so `apt upgrade` picks up the new binary cleanly.

Useful flags:
* `./update-packages.sh --dry-run` — preview planned builds vs skipped packages.
* `./update-packages.sh --no-sync` — skip remote overlay sync.
* `./update-packages.sh --sync-gentoo` — also sync the base `gentoo` tree.
* `./update-packages.sh --force-rebuild` — force rebuild and iteration bump for all visible overlay packages.

## 4. Serving & Client Configuration

Serve `aptly/public/` over HTTP from the project root:

```sh
sudo lighttpd -D -f lighttpd.conf
```

On client Debian/Ubuntu machines:

```sh
curl --fail --silent --show-error --location http://<repo-host>/repo-signing-key.gpg \
  | sudo tee /etc/apt/keyrings/portage-overlay.gpg >/dev/null

echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/portage-overlay.gpg] http://<repo-host>/ portage main" \
  | sudo tee /etc/apt/sources.list.d/portage-overlay.list >/dev/null

sudo apt update
```

## Low-Level Plumbing Commands

Individual pipeline stages can also be invoked manually:

```sh
./install-portage-package.sh <category/package>
./convert-portage-package-installation-to-debian-package.sh out/<category>/<package>
./add-debian-package-to-aptly.sh out/PACKAGE/<deb-file>.deb
```
