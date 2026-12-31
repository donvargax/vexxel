#!/bin/sh
# Builds the compiler from source, as the fork's own image recipe does (tools/suspend/Dockerfile there),
# for when its published image is not used. About 9 GiB of memory at the peak and ten minutes, once.
#
# usage: sh native/compiler.sh OUT  -> OUT/{blood,share,std-store,src,v1}, what native/build.sh takes
#   BLOOD_SRC  a checkout of github.com/donvargax/blood at the commit native/suspend.pin names; not changed
#   STOCK      the stock toolchain folder that builds it (`blood` and `share`), v0.0.28
# Needs clang and lld first on PATH: native/llvm.sh.
set -eu
: "${BLOOD_SRC:?a checkout of the fork}" "${STOCK:?the stock v0.0.28 toolchain folder}"
src=$(cd "$BLOOD_SRC" && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$src"
BLOOD_CACHE_DIR="$work/cache" "$STOCK/blood" --db "$work/db" build -o "$out/blood"
rm -rf "$out/share" "$out/std-store" "$out/src" "$out/v1"
cp -R "$STOCK/share" "$out/share"
BLOOD_CACHE_DIR="$work/cache-std" "$out/blood" build --std-store "$out/std-store"
mkdir "$out/src"
cp -R std pkg package.blood "$out/src/"
# The AWS-LC archive, fetched in a copy of the checkout: locking writes a lockfile.
cp -R "$src" "$work/fetch"
(cd "$work/fetch" && BLOOD_CACHE_DIR="$work/cache-native" "$out/blood" pkg lock && BLOOD_CACHE_DIR="$work/cache-native" "$out/blood" pkg fetch)
mkdir -p "$out/v1/pkgs"
cp -R "$work/cache-native/v1/pkgs/native" "$out/v1/pkgs/"
cp LICENSE LICENSE-suspend THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt "$out/"
