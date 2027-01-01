#!/usr/bin/env bash
# The compiler for native apps run inside the server (`--native`), built on this machine from source:
# the fork at the commit native/suspend.pin names, then native/build.sh. The image does not ship it;
# its tests keep that way of running apps covered. The action .github/actions/native-compiler runs it.
#
#   native-compiler.sh key           prints a name for what the build is made from, for a cache
#   native-compiler.sh build OUT     builds it into OUT, and its LLVM into OUT/llvm
#   native-compiler.sh memory LABEL  prints the job's peak memory so far, where the kernel says
#
# key and build need the stock `blood`; build needs curl, git and xz too, and a C library's headers.
# The fork is built by the stock Blood it forks, which may be older than the one workspace.blood
# pins: `blood` installs that one under ~/.blood.
set -euo pipefail
cd "$(dirname "$0")/../.."
base=0.0.28 # the Blood version the fork in native/suspend.pin is a fork of
commit() {
  local found
  found=$(sed -n 's|^ghcr\.io/donvargax/blood-suspend:\([0-9a-f]\{40\}\)@.*|\1|p' native/suspend.pin)
  [ -n "$found" ] || { echo "native/suspend.pin names no commit of the fork" >&2; return 1; }
  echo "$found"
}
case ${1:-} in
  key)
    at=$(commit)
    {
      echo "$at"
      blood version
      getconf GNU_LIBC_VERSION
      git rev-parse HEAD:native HEAD:.github/scripts/native-compiler.sh
    } | sha256sum | cut -c1-32
    ;;
  build)
    at=$(commit)
    BLOOD_TOOLCHAIN=$base blood version
    stock=$HOME/.blood/toolchains/v$base
    src=$(mktemp -d)
    plain=$(mktemp -d)
    trap 'rm -rf "$src" "$plain"' EXIT
    git init -q "$src"
    git -C "$src" fetch -q --depth 1 https://github.com/donvargax/blood "$at"
    git -C "$src" checkout -q FETCH_HEAD
    started=$SECONDS
    sh native/llvm.sh "$2/llvm"
    export PATH=$2/llvm/bin:$PATH
    BLOOD_SRC=$src STOCK=$stock sh native/compiler.sh "$plain"
    COMPILER=$plain sh native/build.sh "$2"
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
