#!/bin/sh

# ---

export PORTAGE_CONFIGROOT="${PWD}/portage"

# ---

set -gx PORTAGE_OVERRIDE_EPREFIX "${PWD}/portage/"
ln -sfn "${PWD}/portage/venv/share" "${PWD}/portage/share"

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

gpg --armor --export "portage@localhost" > repo-signing-key.pub
gpg --dearmor --output /etc/apt/keyrings/custom-repo.gpg repo-signing-key.pub

aptly repo create --comment="Custom software distribution pool" --component="main" --distribution="portage" portage
aptly publish repo --gpg-key="portage@localhost" --distribution="portage" portage
aptly -config="./aptly.conf" repo create --comment="Custom software distribution pool" --component="main" --distribution="portage" portage
