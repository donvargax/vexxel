#!/bin/sh
# Builds what `vexxeld serve --native OUT` needs: Blood v0.0.25 with the two patches beside this
# file (the live way's patches are not used) and the pass that makes state machines.
# It also gets `repo`, the standard library and Blood's packages with the patch in packages/ (an
# app's `http.serve` takes its requests from the server), and `shim.so`, what a built app calls.
# Without blood_suspend.so beside it the compiler silently builds every app as a plain call, so the
# server will not start without it. About 8 GiB of memory at the peak and ten minutes, once.
#
# usage: sh native/build.sh OUT      -> OUT/{blood,blood_suspend.so,shim.so,repo,std-store,share}
#   BLOOD_SRC  a checkout of Blood at v0.0.25 (427981f4); it is copied, not changed
#   STOCK      the stock v0.0.25 toolchain folder (`blood` and `share`)
#   BLOOD_DB   optional: a compiler database already warm from building Blood; it is copied
# Needs clang, g++ and LLVM's llvm-config (tried with LLVM 23.1.4; the plugin also compiles with 20).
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
for p in "$here"/compiler/*.patch; do git apply "$p"; done
rm -rf .git
export BLOOD_CACHE_DIR="$work/cache"
"$STOCK/blood" --db "$work/db" build -o "$out/blood"
rm -rf "$out/share" "$out/std-store"
cp -R "$STOCK/share" "$out/share"
# The release's std-store does not fit a patched compiler: it builds its own.
"$out/blood" build --std-store "$out/std-store"
# llvm-config's flags are words.
# shellcheck disable=SC2046
g++ $(llvm-config --cxxflags) -fPIC -shared -O2 -Wno-deprecated-declarations -o "$out/blood_suspend.so" "$here/compiler/blood_suspend.cpp"
rm -rf "$out/repo"
mkdir -p "$out/repo"
cp -R "$BLOOD_SRC/std" "$BLOOD_SRC/pkg" "$BLOOD_SRC/package.blood" "$out/repo/"
chmod -R u+w "$out/repo"
(cd "$out/repo" && git init -q . && git apply "$here"/packages/*.patch && rm -rf .git)
# The shim is built beside our std, so that it needs no other checkout.
mkdir -p "$work/shim"
cp -R "$out/repo/std" "$out/repo/package.blood" "$work/shim/"
cp -R "$here/shim" "$work/shim/shim"
printf 'Workspace { members: ["std", "shim"] }\n' >"$work/shim/workspace.blood"
(cd "$work/shim" && "$out/blood" --db "$work/shim-db" build shim --emit cdylib --release -o "$out/shim.so")
