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
for word in one two three large; do
    cp -R "$root/testdata/wasm-twins/says" "$work/$word"
    sed -i "s/^const SAYS: str = \"WORD\"/const SAYS: str = \"$word\"/" "$work/$word/main.blood"
    build "$work/$word" says.main "says-$word"
done
build "$root/testdata/wasm-twins/checked" checked.main checked
build "$root/testdata/wasm-twins/setup-fails" setupfails.main setup-fails
build "$root/testdata/wasm-twins/notes-log" noteslog.main notes-log
