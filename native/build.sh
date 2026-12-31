#!/bin/sh
# Builds what `vexxeld serve --native OUT` needs from a compiler that makes state machines itself:
# the `suspend` branch of github.com/donvargax/blood, at the commit native/suspend.pin names. To the
# compiler it adds `repo`, the standard library and Blood's packages with the patches in packages/ (an
# app's `http.serve` takes its requests from the server), and `shim.so`, what a built app calls.
# `v1` holds the AWS-LC archive an app that uses crypto.awslc or tls.awslc links, so that the server
# builds it with no network: it copies it into the apps' Blood cache.
#
# usage: COMPILER=DIR sh native/build.sh OUT      -> OUT/{blood,shim.so,repo,std-store,share,v1}
#   COMPILER   a folder with `blood`, `share`, `std-store`, `src` and `v1`: /opt/blood-suspend of the fork's
#              image, or what native/compiler.sh built. It is copied, not changed.
# Needs clang and lld first on PATH, as every build of an app does: native/llvm.sh.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
: "${COMPILER:?the compiler, as the fork's image has it}"
from=$(cd "$COMPILER" && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rm -rf "$out/share" "$out/std-store" "$out/repo" "$out/v1"
cp "$from/blood" "$out/blood"
cp -R "$from/share" "$from/std-store" "$from/v1" "$out/"
cp -R "$from/src" "$out/repo"
chmod -R u+w "$out/repo"
(cd "$out/repo" && git init -q . && git apply "$here"/packages/*.patch && rm -rf .git)
# The shim is built beside our std, so that it needs no other checkout.
mkdir "$work/shim"
cp -R "$out/repo/std" "$out/repo/package.blood" "$work/shim/"
cp -R "$here/shim" "$work/shim/shim"
printf 'Workspace { members: ["std", "shim"] }\n' >"$work/shim/workspace.blood"
(cd "$work/shim" && BLOOD_CACHE_DIR="$work/cache" "$out/blood" --db "$work/shim-db" build shim --emit cdylib --release -o "$out/shim.so")
