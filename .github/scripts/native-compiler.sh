#!/usr/bin/env bash
# The compiler the image ships (the Dockerfile's compiler stage), built on this machine: Blood's
# source at the Dockerfile's commit, the live way's patches, then native/build.sh. The action
# .github/actions/native-compiler runs it.
#
#   native-compiler.sh key           prints a name for what the build is made from, for a cache
#   native-compiler.sh build OUT     builds it into OUT
#   native-compiler.sh memory LABEL  prints the job's peak memory so far, where the kernel says
#
# key and build need LLVM 20 first on PATH (clang, lld, llvm-config), g++ and the stock `blood`.
set -euo pipefail
cd "$(dirname "$0")/../.."
commit() {
  local found
  found=$(sed -n 's|.*github\.com/anomalyco/blood \([0-9a-f]\{40\}\).*|\1|p' Dockerfile)
  [ -n "$found" ] || { echo "the Dockerfile names no Blood commit" >&2; return 1; }
  echo "$found"
}
case ${1:-} in
  key)
    at=$(commit)
    {
      echo "$at"
      blood version
      llvm-config --version
      g++ -dumpfullversion
      getconf GNU_LIBC_VERSION
      git rev-parse HEAD:live/compiler HEAD:native HEAD:.github/scripts/native-compiler.sh
    } | sha256sum | cut -c1-32
    ;;
  build)
    at=$(commit)
    stock=$(dirname "$(command -v blood)")
    src=$(mktemp -d)
    trap 'rm -rf "$src"' EXIT
    git init -q "$src"
    git -C "$src" fetch -q --depth 1 https://github.com/anomalyco/blood "$at"
    git -C "$src" checkout -q FETCH_HEAD
    sh live/compiler/apply.sh "$src"
    started=$SECONDS
    BLOOD_SRC=$src STOCK=$stock sh native/build.sh "$2"
    echo "native compiler: built in $((SECONDS - started)) s"
    ;;
  memory)
    # The high-water mark of this process's cgroup, page cache included: in a job container, the
    # container's, since it started.
    peak=/sys/fs/cgroup$(sed -n 's/^0:://p' /proc/self/cgroup)/memory.peak
    if [ -r "$peak" ]; then
      echo "memory: peak $(cat "$peak") bytes ($2); $(grep MemTotal /proc/meminfo | tr -s ' ')"
    else
      echo "memory: no memory.peak to read ($2)"
    fi
    ;;
  *)
    echo "usage: native-compiler.sh key | build OUT | memory LABEL" >&2
    exit 2
    ;;
esac
