# Portage for Debian Dev-notes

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

## Low-Level Plumbing Commands

Individual pipeline stages can also be invoked manually:

```sh
./install-portage-package.sh <category/package>
./convert-portage-package-installation-to-debian-package.sh out/<category>/<package>
./add-debian-package-to-aptly.sh out/PACKAGE/<deb-file>.deb
```

## Layout

```
/
├── .env                                                      : keys used for your aptly instance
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

## Our usage of software

| Software | Role |
| :------- | :--- |
| Perl     | Language for any plumbing script more complex than sequential forks |
| Portage  | Not surprisingly, Portage fetches and compiles the Portage packages |
| fpm      | Used for repackaging what Portage created |
| Aptly    | Used for setting up and managing your Debian repository |
