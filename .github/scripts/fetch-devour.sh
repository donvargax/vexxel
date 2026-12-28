#!/usr/bin/env bash
# Puts Devour (github.com/fahmiirsyadk/devour, MIT), pinned by its checksum, in the folder given
# and prints its path. Linux x86-64 only; prints nothing elsewhere.
set -euo pipefail
out=${1:?usage: fetch-devour.sh FOLDER}
version=v0.1.3
sha=20e7f64c7d8fdfdd0a5d9f80d37c41d53b8acf334b99372435459821b93e93ad
[ "$(uname -s)-$(uname -m)" = Linux-x86_64 ] || exit 0
mkdir -p "$out"
out=$(cd "$out" && pwd)
if [ ! -x "$out/devour" ]; then
  curl -sSfL -o "$out/devour.part" "https://github.com/fahmiirsyadk/devour/releases/download/$version/devour-linux-x86_64"
  echo "$sha  $out/devour.part" | sha256sum -c >&2
  chmod +x "$out/devour.part"
  mv "$out/devour.part" "$out/devour"
fi
echo "$out/devour"
