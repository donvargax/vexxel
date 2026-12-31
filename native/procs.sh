#!/bin/sh
# Builds what `vexxeld serve --procs OUT` needs from one compiler: that compiler, with its standard
# library and packages patched by packages-procs/, so that `pkg/http` listens on a free loopback
# port whatever address an app names, and the server can reach each app without two copies
# colliding.
#
# usage: COMPILER=DIR sh native/procs.sh OUT -> OUT/{blood,std-store,share,repo,v1,stamp}
#   COMPILER  a folder with `blood`, `share`, `std-store`, `src` (the source of its `std` and `pkg`,
#             and `package.blood`) and `v1` (the native archives an app may link). It is copied,
#             not changed.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
: "${COMPILER:?the compiler's folder}"
from=$(cd "$COMPILER" && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
rm -rf "$out/share" "$out/std-store" "$out/repo" "$out/v1"
cp "$from/blood" "$out/blood"
cp -R "$from/share" "$from/std-store" "$from/v1" "$out/"
cp "$from"/LICENSE* "$from/THIRD-PARTY-NOTICES.md" "$from/UNICODE-LICENSE.txt" "$out/"
cp -R "$from/src" "$out/repo"
chmod -R u+w "$out/repo"
# No app builds tests, and they are most of the size. A package that is nothing but tests keeps
# them: Blood refuses a package with no source.
find "$out/repo" -name '*_tests.blood' | while IFS= read -r file; do
    other=$(find "$(dirname "$file")" -name '*.blood' ! -name '*_tests.blood' ! -name package.blood)
    [ -z "$other" ] || rm "$file"
done
(cd "$out/repo" && git init -q . && git apply "$here"/packages-procs/*.patch && rm -rf .git)
# The server runs as another user than the one that made this folder, and a copy keeps its source's
# modes.
chmod -R a+rX "$out"
# Names this toolchain: a program built with another is built again.
(cd "$out" && { sha256sum blood; find repo -type f -exec sha256sum {} + | LC_ALL=C sort; } | sha256sum | cut -c1-16) >"$out/stamp"
