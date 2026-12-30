#!/usr/bin/env bash
# Builds the sample app and the scenarios' guests to Wasm, into the folder given: the scenarios
# read them from GUESTS_DIR.
set -euo pipefail
out=${1:?usage: build-guests.sh FOLDER}
mkdir -p "$out"
out=$(cd "$out" && pwd)
root=$(cd "$(dirname "$0")/../.." && pwd)
command -v cygpath >/dev/null && out=$(cygpath -m "$out")
for dir in "$root/examples/hello" "$root/examples/echo" "$root/testdata/hog" "$root/testdata/page" "$root/testdata/warming" "$root"/testdata/notes[0-9] "$root/testdata/notesbad"; do
  name=$(basename "$dir")
  (cd "$dir" && BLOOD_CPU=-mno-simd128 blood build "$name.main" --target wasm32-wasip1 -o "$out/$name.wasm")
done
