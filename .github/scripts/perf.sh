#!/usr/bin/env bash
# The performance measurement, as the Performance workflow runs it and as you can run it by hand:
# it builds the checkout this script is in, loads it, and writes OUT/report.md. It judges nothing.
# Everything is built and run in containers, on their own loopback: no port of the host is used,
# and nothing is written into a checkout. The child app is built twice: by the shipping compiler,
# and by the suspend compiler that perf-suspend.pin names, which is measured only.
#
# usage: bash .github/scripts/perf.sh [--base CHECKOUT] [--out DIR]
#   --base CHECKOUT   a second checkout, loaded in turns with this one and reported as "main"
#   --out DIR         a new or empty folder for the report and raw results (a new one under TMPDIR)
#
# Needs an x86-64 Linux host with bash, git, GNU tar and Docker or Podman, and a network to
# download the pinned compilers and LLVM. The apps and the measuring scripts are this checkout's.
#
#   PERF_ENGINE  docker or podman; docker when it is there
#   PERF_CPUS    the CPUs the load and the servers are pinned to, as taskset takes them (all)
#   ROUNDS, SECONDS_WARM, SECONDS_LOAD, CLIENTS, BUSY_CLIENTS, WAITING_CLIENTS: perf-measure.sh
set -euo pipefail
usage() { echo "usage: bash .github/scripts/perf.sh [--base CHECKOUT] [--out DIR]" >&2; exit 2; }
here=$(cd "$(dirname "$0")/../.." && pwd)
base= out=
while [ $# -gt 0 ]; do
    case $1 in
        --base) base=$(cd "${2:?}" && pwd); shift 2 ;;
        --out) out=${2:?}; shift 2 ;;
        *) usage ;;
    esac
done
engine=${PERF_ENGINE:-$(command -v docker >/dev/null && echo docker || echo podman)}
command -v "$engine" >/dev/null || { echo "neither docker nor podman is on PATH" >&2; exit 1; }
[ -n "$out" ] || out=$(mktemp -d "${TMPDIR:-/tmp}/vexxel-perf.XXXXXX")
mkdir -p "$out"
out=$(cd "$out" && pwd)
[ -z "$(ls -A "$out")" ] || { echo "not empty, left alone: $out" >&2; exit 1; }

# This run's own volume and container, removed at the end. The tool images stay, for the next run.
run=vexxel-perf-$$-$RANDOM
context=$(mktemp -d)
finish() {
    "$engine" rm -f "$run" >/dev/null 2>&1 || true
    "$engine" volume rm "$run" >/dev/null 2>&1 || true
    rm -rf "$context"
}
trap finish EXIT
trap 'exit 130' INT TERM
"$engine" volume create "$run" >/dev/null

problems=
problem() { problems+=$1$'\n'; echo "$1" >&2; }

# REF: as every engine takes it. Podman 3 takes no tag beside a digest, and may not guess the
# registry of a short name.
full() {
    local ref
    ref=$(sed 's/:[^:@/]*@/@/' <<<"$1")
    case $ref in *.*/*) echo "$ref" ;; */*) echo "docker.io/$ref" ;; *) echo "docker.io/library/$ref" ;; esac
}

# CHECKOUT: the tool image of the versions it pins.
tools() {
    local from=$1 base_image live suspend blood tag
    base_image=$(sed -n 's/^FROM \(ubuntu:[^ ]*\) AS base$/\1/p' "$from/Dockerfile")
    live=$(sed -n 's/^ARG LIVE_COMPILER=//p' "$from/Dockerfile")
    suspend=$(grep -v '^#' "$from/native/suspend.pin")
    blood=$(sed -n 's/^ *toolchain: *"\([^"]*\)".*/\1/p' "$from/workspace.blood")
    if [ -z "$base_image" ] || [ -z "$live" ] || [ -z "$suspend" ] || [ -z "$blood" ]; then
        echo "$from does not pin its base image and compilers where perf.sh reads them" >&2
        return 1
    fi
    cp "$from/native/llvm.sh" "$context/llvm.sh"
    tag=$({ echo "$base_image $live $suspend $blood"; cat "$here/.github/scripts/perf.Dockerfile" "$context/llvm.sh"; } | sha256sum | cut -c1-16)
    tag=vexxel-perf-tools:$tag
    "$engine" build -t "$tag" -f "$here/.github/scripts/perf.Dockerfile" \
        --build-arg "BASE=$(full "$base_image")" --build-arg "LIVE_COMPILER=$(full "$live")" \
        --build-arg "SUSPEND_COMPILER=$(full "$suspend")" --build-arg "BLOOD_VERSION=$blood" "$context" >&2 || return 1
    echo "$tag"
}

# IMAGE ARGS...: a container of this run, with its volume at /work.
inside() {
    local image=$1
    shift
    "$engine" run --rm -i --name "$run" -v "$run:/work" "$image" "$@"
}

# CHECKOUT NAME IMAGE: its files, uncommitted ones too, to /work/src/NAME. tar is kept from
# changing modes, as in perf.Dockerfile.
copy() {
    (cd "$1" && git ls-files -z --cached --others --exclude-standard | tar --null --ignore-failed-read -T - -cf -) |
        inside "$3" sh -c "umask 000 && mkdir -p /work/src/$2 &&
            tar --no-same-owner --no-same-permissions -xf - -C /work/src/$2 && chmod -R go-w /work/src"
}

# CHECKOUT: its commit, and whether its files differ from it.
revision() {
    local rev
    rev=$(git -C "$1" rev-parse HEAD)
    [ -z "$(git -C "$1" status --porcelain)" ] || rev+=" with local changes"
    echo "$rev"
}

head_image=$(tools "$here") || { echo "could not build the tool image" >&2; exit 1; }
copy "$here" candidate "$head_image"
inside "$head_image" sh -c 'mkdir -p /work/kit/apps /work/out &&
    cp /work/src/candidate/.github/scripts/perf-*.sh /work/kit/ &&
    cd /work/src/candidate && cp -R examples/todobackend testdata/perf-waits testdata/page /work/kit/apps/'

# NAME IMAGE: builds that side. What fails is in the report.
build() {
    inside "$2" bash -c "cd /work/src/$1 && bash /work/kit/perf-build.sh /work/out $1" || problem "$1: the build did not run"
}
build candidate "$head_image"
# The suspend compiler, copied out of its own image. Without it the other columns are still measured.
suspend_child=$(grep -v '^#' "$here/.github/scripts/perf-suspend.pin")
if inside "$(full "$suspend_child")" sh -c 'cp -R /opt/blood-suspend /work/suspend-compiler' </dev/null; then
    inside "$head_image" bash -c "cd /work/src/candidate && bash /work/kit/perf-build.sh /work/out suspend /work/suspend-compiler" ||
        problem "suspend child: the build did not run"
else
    problem "suspend child: could not get its compiler, $suspend_child"
fi
# CHECKOUT NAME: one line naming its compilers.
compilers() {
    echo "- $2: child app and its server built by \`$(sed -n 's/^ARG LIVE_COMPILER=//p' "$1/Dockerfile")\`;" \
        "in-process app by \`$(grep -v '^#' "$1/native/suspend.pin")\`;" \
        "the other programs by Blood $(sed -n 's/^ *toolchain: *"\([^"]*\)".*/\1/p' "$1/workspace.blood")."
}
used="$(compilers "$here" "This change")
- Suspend child app: \`$suspend_child\`, under this change's server."
BASE_SHA= HEAD_SHA=$(revision "$here")
if [ -n "$base" ]; then
    BASE_SHA=$(revision "$base")
    used="$(compilers "$base" main)
$used"
    if base_image=$(tools "$base") && copy "$base" base "$base_image"; then
        build base "$base_image"
    else
        problem "main: could not build its tool image or copy it"
    fi
fi

settings=()
for name in ROUNDS SECONDS_WARM SECONDS_LOAD CLIENTS BUSY_CLIENTS WAITING_CLIENTS PERF_CPUS; do
    [ -z "${!name:-}" ] || settings+=(-e "$name=${!name}")
done
where="by hand, not in CI"
[ "${GITHUB_ACTIONS:-}" != true ] || where="GitHub Actions"
"$engine" run --rm --name "$run" -v "$run:/work" ${settings[@]+"${settings[@]}"} "$head_image" \
    bash -c 'pin=(); [ -z "${PERF_CPUS:-}" ] || pin=(taskset -c "$PERF_CPUS")
        ${pin[@]+"${pin[@]}"} bash /work/kit/perf-measure.sh /work/kit /work/out' ||
    problem "the loads did not finish"

inside "$head_image" env BASE_SHA="$BASE_SHA" HEAD_SHA="$HEAD_SHA" SETUP_PROBLEMS="$problems" \
    PERF_WHERE="$where" PERF_CPUS="${PERF_CPUS:-}" COMPILERS="Compilers:

$used" \
    bash -c 'bash /work/kit/perf-report.sh /work/out >/work/out/report.md' </dev/null
# The report, every round's figures, and the builds', servers' and deploys' logs.
inside "$head_image" sh -c 'cd /work/out && find . -maxdepth 3 -type f \( -name report.md -o -name problems -o -name "*.log" -o -path "./results/*" \) | tar -cf - -T -' </dev/null |
    tar -xf - -C "$out"
cat "$out/report.md"
echo
echo "report: $out/report.md   raw results and logs: $out" >&2
