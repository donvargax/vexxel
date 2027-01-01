#!/usr/bin/env bash
# Builds the image run.sh runs in, with docker or with $DOCKER, and tags it as the argument says.
set -euo pipefail
cd "$(dirname "$0")/../.."
tag=${1:?usage: image.sh TAG}
base=$(sed -n 's|^ *container: *\(mcr\.microsoft\.com/devcontainers/cpp:[^ ]*\)$|\1|p' .github/workflows/ci.yml | head -n 1)
live=$(sed -n 's/^ARG LIVE_COMPILER=//p' Dockerfile)
suspend=$(cat native/suspend.pin)
blood=$(sed -n 's/^ *toolchain: *"\([^"]*\)".*/\1/p' workspace.blood)
for value in "$base" "$live" "$suspend" "$blood"; do
    [ -n "$value" ] || { echo "image.sh: a pin could not be read" >&2; exit 1; }
done
context=$(mktemp -d)
trap 'rm -rf "$context"' EXIT
cp native/llvm.sh .github/modes/Dockerfile "$context/"
${DOCKER:-docker} build -t "$tag" --build-arg BASE="$base" --build-arg LIVE_COMPILER="$live" \
    --build-arg SUSPEND_COMPILER="$suspend" --build-arg BLOOD_VERSION="$blood" "$context"
