#!/usr/bin/env bash
# Builds what perf-measure.sh runs for one side of the comparison, from the checkout it is run in:
# the server and the vexxel command of that revision, the Wasm app with that revision's Blood, and
# the native compiler the job made for it (NATIVE_DIR, moved aside so that the other side can make
# its own). What fails is written to OUT/SIDE/problems, and the rest is still built.
#
# The server is built as that revision's image builds it: by the native compiler where its Dockerfile
# says so, else by the stock one.
#
# usage: perf-build.sh KIT OUT SIDE    KIT holds apps/, the same apps for both sides
#   NATIVE_DIR       the compiler's folder, when NATIVE_READY is "success"
#   NATIVE_LLVM_BIN  the clang and lld it builds apps with; perf-measure.sh puts them first on PATH
set -euo pipefail
kit=$(cd "${1:?usage: perf-build.sh KIT OUT SIDE}" && pwd)
mkdir -p "${2:?}"
out=$(cd "$2" && pwd)/${3:?}
mkdir "$out"

# NAME COMMAND...: the command's output goes to OUT/SIDE/NAME.log.
step() {
    local name=$1
    shift
    if ! "$@" >"$out/$name.log" 2>&1; then
        echo "$name" >>"$out/problems"
        echo "could not build $name:"
        tail -n 40 "$out/$name.log"
    fi
}
step packages blood pkg fetch
server() {
    local compiler=blood path=$PATH
    if grep -q '^ENV PATH=/opt/blood-suspend:' Dockerfile; then
        compiler=${NATIVE_DIR:?no native compiler}/blood
        path=${NATIVE_LLVM_BIN:+$NATIVE_LLVM_BIN:}$PATH
    fi
    PATH=$path "$compiler" build vexxeld.main --release -o "$out/vexxeld"
}
step server server
step command blood build vexxel.main --release -o "$out/vexxel"
wasm_app() { (cd "$kit/apps/page" && BLOOD_CPU=-mno-simd128 blood build page.main --target wasm32-wasip1 -o "$out/page.wasm"); }
step wasm-app wasm_app
if [ "${NATIVE_READY:-}" = success ] && [ -x "${NATIVE_DIR:-}/blood" ]; then
    # The server is given the compiler at the path it was built at: perf-measure.sh moves it back.
    echo "$NATIVE_DIR" >"$out/native-home"
    echo "${NATIVE_LLVM_BIN:-}" >"$out/native-llvm"
    mv "$NATIVE_DIR" "$out/native"
else
    echo native-compiler >>"$out/problems"
fi
