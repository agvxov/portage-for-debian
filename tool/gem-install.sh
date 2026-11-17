#!/bin/sh

if ! command -v fpm >/dev/null 2>&1; then
    sudo gem install --no-document fpm
fi