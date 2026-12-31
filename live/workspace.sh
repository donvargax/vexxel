#!/bin/sh
# sh live/workspace.sh DIR [BLOOD ARGS...]: puts the server's packages and the live ones in one
# workspace at DIR/ws and runs `blood ARGS` there; `build -o` paths are then relative to DIR/ws.
# The sources are copies: run it again after an edit.
# After a dependency changes, `blood pkg lock` in DIR/ws and copy its package.lock back here.
set -eu
live=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$live")
mkdir -p "$1/ws/pkg"
ws=$(cd "$1/ws" && pwd)
shift
for p in "$root"/pkg/vexxeld "$root"/pkg/apps "$root"/pkg/wasm "$root"/pkg/packed "$live"/pkg/*; do
    mkdir -p "$ws/pkg/${p##*/}"
    cp -R "$p/." "$ws/pkg/${p##*/}/"
done
# The server's own program and tests stay out: as a dependency of `live` it is no program root and
# holds only what `live` grants it.
rm -f "$ws"/pkg/vexxeld/entry.blood "$ws"/pkg/vexxeld/*_tests.blood
sed -i.bak '/^ *entry: "vexxeld.main"$/d' "$ws/pkg/vexxeld/package.blood" && rm "$ws/pkg/vexxeld/package.blood.bak"
cp "$root/workspace.blood" "$ws/"
[ ! -f "$live/package.lock" ] || cp "$live/package.lock" "$ws/"
[ $# = 0 ] || { cd "$ws" && blood "$@"; }
