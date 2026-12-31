#!/bin/sh
# Builds what `vexxeld serve --procs OUT` needs: a stock Blood toolchain, and its standard library
# and packages with the patch in packages-procs/, which has `pkg/http` listen on a free loopback
# port whatever address an app names, so that the server can reach it and two copies never collide.
#
# usage: STOCK=DIR BLOOD_SRC=DIR sh native/procs.sh OUT -> OUT/{blood,std-store,share,repo,stamp}
#   STOCK      a release toolchain of the Blood that workspace.blood pins.
#   BLOOD_SRC  that release's source: its `std`, `pkg` and `package.blood`.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
: "${STOCK:?a release toolchain of Blood}"
: "${BLOOD_SRC:?the source of that release}"
mkdir -p "$1"
out=$(cd "$1" && pwd)
rm -rf "$out/share" "$out/std-store" "$out/repo"
mkdir "$out/repo"
cp "$STOCK/blood" "$out/blood"
cp -R "$STOCK/share" "$STOCK/std-store" "$out/"
cp "$STOCK/LICENSE" "$STOCK/THIRD-PARTY-NOTICES.md" "$STOCK/UNICODE-LICENSE.txt" "$out/"
cp -R "$BLOOD_SRC/std" "$BLOOD_SRC/pkg" "$BLOOD_SRC/package.blood" "$out/repo/"
chmod -R u+w "$out/repo"
# No app builds them, and they are most of the size.
find "$out/repo" -name '*_tests.blood' -delete
(cd "$out/repo" && git init -q . && git apply "$here"/packages-procs/*.patch && rm -rf .git)
# Names this toolchain: an app's build folder made with another is made again.
(cd "$out" && { sha256sum blood; find repo -type f -exec sha256sum {} + | LC_ALL=C sort; } | sha256sum | cut -c1-16) >"$out/stamp"
