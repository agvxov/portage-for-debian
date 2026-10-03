#!/bin/sh

# ---

export PORTAGE_CONFIGROOT=/home/anon/Swap/my-notes/portage-on-debian

# ---

set -gx PORTAGE_OVERRIDE_EPREFIX "/home/anon/Swap/my-notes/portage-on-debian/"
ln -sfn /home/anon/Swap/my-notes/portage-on-debian/portage/venv/share /home/anon/Swap/my-notes/portage-on-debian/share
