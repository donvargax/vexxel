#!/usr/bin/env bash
# Builds the Wasm counterparts of the scenarios' native-source apps (testdata/wasm-twins) into the
# folder given, beside the guests.
set -euo pipefail
out=${1:?usage: build-wasm-twins.sh FOLDER}
mkdir -p "$out"
out=$(cd "$out" && pwd)
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
build() { # FOLDER ENTRY NAME
    (cd "$1" && BLOOD_CPU=-mno-simd128 blood build "$2" --target wasm32-wasip1 -o "$out/$3.wasm")
}
for word in one two three large listened; do
    cp -R "$root/testdata/wasm-twins/says" "$work/$word"
    sed -i "s/^const SAYS: str = \"WORD\"/const SAYS: str = \"$word\"/" "$work/$word/main.blood"
    build "$work/$word" says.main "says-$word"
done
routes() { # NAME SED
    cp -R "$root/testdata/wasm-twins/routes" "$work/$1"
    sed -i "$2" "$work/$1/main.blood"
    build "$work/$1" routes.main "$1"
}
for word in one two; do routes "routes-$word" "s/^const SAYS: str = \"WORD\"/const SAYS: str = \"$word\"/"; done
routes routes-pooled ''
routes routes-alone 's/^const WORK_STATUS: u32 = 201/const WORK_STATUS: u32 = 200/; s/^const WORK: str = "worked"/const WORK: str = "inline"/'
build "$root/testdata/wasm-twins/checked" checked.main checked
build "$root/testdata/wasm-twins/setup-fails" setupfails.main setup-fails
build "$root/testdata/wasm-twins/notes-log" noteslog.main notes-log
