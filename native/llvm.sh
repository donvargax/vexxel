#!/bin/sh
# Puts the clang and lld that the server and the compiler build apps with in OUT/bin: LLVM 23.1.4, the
# release the compiler's author tested with, from LLVM's own release on GitHub. Ubuntu 24.04's LLVM 20
# does not take what the compiler writes for a function that can pause ("Intrinsic has incorrect
# return type! ptr @llvm.coro.end"). x86-64 Linux. Downloads 2 GB, unpacks 0.5 GB of it.
#
# usage: sh native/llvm.sh OUT      (needs curl, tar and xz)
set -eu
version=23.1.4
sum=25d814fda50d5fb0084b42be09605d8b1595d49d5e2e03a3345d7e112ff6f9f3
name=LLVM-$version-Linux-X64
mkdir -p "$1"
out=$(cd "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -sSfL --retry 3 -o "$work/llvm.tar.xz" "https://github.com/llvm/llvm-project/releases/download/llvmorg-$version/$name.tar.xz"
echo "$sum  $work/llvm.tar.xz" | sha256sum -c - >/dev/null
major=${version%%.*}
tar -C "$out" -I 'xz -T0' --strip-components=1 -xf "$work/llvm.tar.xz" \
    "$name/bin/clang" "$name/bin/clang++" "$name/bin/clang-$major" \
    "$name/bin/lld" "$name/bin/ld.lld" "$name/bin/wasm-ld" "$name/lib/clang/$major/include"
"$out/bin/clang" --version | head -1
