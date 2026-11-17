#!/bin/sh

# ---

export PORTAGE_CONFIGROOT=/home/anon/Swap/my-notes/portage-on-debian/portage

# ---

set -gx PORTAGE_OVERRIDE_EPREFIX "/home/anon/Swap/my-notes/portage-on-debian/portage/"
ln -sfn /home/anon/Swap/my-notes/portage-on-debian/portage/venv/share /home/anon/Swap/my-notes/portage-on-debian/portage/share

# ---

fpm \
  --input-type dir \
  --output-type deb \
  --name "example" \
  --version "1.0.0" \
  --iteration "1" \
  --architecture "amd64" \
  --chdir "out/app-text/tree" \
  --maintainer "anon <anon@example.com>" \
  --description "Example package converted from Portage staging tree" \
  --package "./" \
  .

# ---

gpg --armor --export "david.kovacs.ext@siemens.com" > repo-signing-key.pub
gpg --dearmor --output /etc/apt/keyrings/custom-repo.gpg repo-signing-key.pub

aptly repo create --comment="Custom software distribution pool" --component="main" --distribution="resolute" my-repo
aptly publish repo --gpg-key="david.kovacs.ext@siemens.com" --distribution="resolute" my-repo
aptly -config="./aptly.conf" repo create --comment="Custom software distribution pool" --component="main" --distribution="resolute" my-repo
