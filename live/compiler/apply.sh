#!/bin/sh
# Applies the live way's patches to a checkout of Blood at v0.0.25, in the one order they fit.
# usage: sh apply.sh BLOOD_SRC      (BLOOD_SRC is changed in place)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
cd "$1"
for p in compiler quick-path integrate hosting; do git apply "$here/$p.patch"; done
