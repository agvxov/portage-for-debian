#!/bin/bash

set -eu

tool/apt-install.sh
tool/gem-install.sh
tool/init-aplty.sh

if ! [[ -d portage/source/ ]]; then
    mkdir --parents portage
    git clone --depth 1 https://github.com/gentoo/portage.git portage/source
fi

if ! [[ -x portage/venv/bin/python ]]; then
    python3 -m venv portage/venv
fi

tool/alias-symlinker.pl portage/venv/bin/
