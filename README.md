# Portage on Debian

This project builds Gentoo Portage packages
on Debian derivatives
and converts the results into `.deb` packages.

# Plan
* debian compiles portage packages, so the binary is debian/ubuntu compatible
* a thin wrapper extracts and collets relevant metadata
    + name
    + url
    + dependencies
    + description
* fpm is invoked
* the artifacts are distributed

## Layout
```
/
├── bootstrap.sh                : install dependencies and initialize project
├── install-portage-package.sh  : NAME into out/
├── out/                        : Portage output location
├── portage/                    : files required for operating Portage
│   ├── source/                 : Portage source checkout
│   ├── venv/                   : Portage virtual environment
│   └── {etc,usr,tmp}           : Portage config/cache
XXX
```

## Bootstrap

Run `./bootstrap.sh` from the project directory to prepare the build environment.

The boostrap process:
* installs required packages (system/ruby/etc)
* checks out Portage (configured for Debian compatible exec)
* initializes aptly and a signing key (feel free to replace with your own)
