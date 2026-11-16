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

## Notes
* currently, the out dir is too polluted
    + drwxrwxr-x 0/0               0 2026-10-03 17:43 ./var/cache/edb/dep/home/anon/Swap/my-notes/portage-on-debian/var/db/repos/gentoo/
    + ./var/lib/gentoo/news/news-gentoo.unread
