#!/bin/sh

if ! command -v fpm >/dev/null 2>&1; then
    gem install --no-document fpm
fi
