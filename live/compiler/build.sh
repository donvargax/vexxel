#!/bin/sh
# Builds the patched compiler: Blood v0.0.25 and the four patches beside this file, with the stock
# v0.0.25 release. About 8 GiB of memory at the peak and ten minutes, once.
#
# usage: sh build.sh OUT      -> OUT/{blood,std-store,share}
#   BLOOD_SRC  a checkout of Blood at v0.0.25 (427981f4); it is copied, not changed
#   STOCK      the stock v0.0.25 toolchain folder (`blood` and `share`)
#   BLOOD_DB   optional: a compiler database already warm from building Blood; it is copied
set -eu
here=$(cd "$(dirname "$0")" && pwd)
: "${BLOOD_SRC:?a checkout of Blood at v0.0.25}" "${STOCK:?the stock v0.0.25 toolchain folder}"
mkdir -p "$1"
out=$(cd "$1" && pwd)
work=$(mktemp -d)
trap 'chmod -R u+w "$work" && rm -rf "$work"' EXIT
cp -R "$BLOOD_SRC" "$work/blood"
chmod -R u+w "$work/blood"
if [ -n "${BLOOD_DB:-}" ]; then
    cp -R "$BLOOD_DB" "$work/db"
    chmod -R u+w "$work/db"
fi
cd "$work/blood"
rm -rf .git && git init -q .
for p in compiler quick-path integrate hosting; do git apply "$here/$p.patch"; done
rm -rf .git
export BLOOD_CACHE_DIR="$work/cache"
"$STOCK/blood" --db "$work/db" build -o "$out/blood"
rm -rf "$out/share" "$out/std-store"
cp -R "$STOCK/share" "$out/share"
# The release's std-store does not fit a patched compiler: it builds its own.
"$out/blood" build --std-store "$out/std-store"
