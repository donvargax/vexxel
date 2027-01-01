#!/usr/bin/env bash
# Builds what perf-measure.sh runs for one side, from the checkout it is run in, inside the tool
# image of that checkout (perf.Dockerfile). What fails is written to OUT/SIDE/problems, and the
# rest is still built.
#
#   vexxeld, native/   the server and the compiler for apps inside it (--native)
#   vexxeld-live, procs/  the server and toolchain the image ships, for apps as processes (--procs)
#   vexxel, page.wasm  the command and the Wasm app
#
# usage: perf-build.sh OUT SIDE [COMPILER]    the apps are those beside this script, the same for
# all sides. With COMPILER, a compiler's folder, only its toolchain for apps as processes is built:
# perf-measure.sh runs it under the server of the candidate side.
set -euo pipefail
kit=$(cd "$(dirname "$0")" && pwd)
mkdir -p "${1:?usage: perf-build.sh OUT SIDE}"
out=$(cd "$1" && pwd)/${2:?}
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
if [ -n "${3:-}" ]; then
    step child-toolchain env COMPILER="$3" sh native/procs.sh "$out/procs"
    exit 0
fi
step packages blood pkg fetch
step server blood build vexxeld.main --release -o "$out/vexxeld"
step command blood build vexxel.main --release -o "$out/vexxel"
wasm_app() { (cd "$kit/apps/page" && BLOOD_CPU=-mno-simd128 blood build page.main --target wasm32-wasip1 -o "$out/page.wasm"); }
step wasm-app wasm_app
# The server builds apps with this side's LLVM, also when the other side's image measures it.
step llvm cp -R /opt/llvm "$out/llvm"
step native-compiler env COMPILER=/opt/blood-suspend sh native/build.sh "$out/native"
step child-toolchain env COMPILER=/opt/blood-live sh native/procs.sh "$out/procs"
child_server() {
    local path=/opt/blood-live:$PATH
    PATH=$path sh live/workspace.sh "$out/live" pkg fetch &&
        PATH=$path sh live/workspace.sh "$out/live" build live.main --release -o "$out/vexxeld-live"
}
step child-server child_server
