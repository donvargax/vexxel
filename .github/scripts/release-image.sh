#!/usr/bin/env bash
# Publishes the container image: builds it from this checkout, runs the README's quick start on
# that very image (image-test.sh), then pushes it as VERSION and as latest. Nothing else is made: no
# git tag and no commit. It pushes with the Docker login it finds (`docker login ghcr.io`).
#
# usage: bash .github/scripts/release-image.sh VERSION     (such as 0.1.0)
#   VEXXEL_IMAGE_REPO   where it goes, the image the README's quick start names unless set
#   VEXXEL_PORT, VEXXEL_CONTROL_PORT   the quick start's ports, when 8080 or 8081 is taken
set -euo pipefail
cd "$(dirname "$0")/../.."
version=${1:?usage: release-image.sh VERSION}
repo=${VEXXEL_IMAGE_REPO:-$(sed -n 's/^image=${VEXXEL_IMAGE:-\(.*\):latest}$/\1/p' README.md)}
bash .github/scripts/image-test.sh
for tag in "$version" latest; do
    docker tag vexxel:local "$repo:$tag"
    docker push "$repo:$tag"
done
echo "published $repo:$version and $repo:latest, built from commit $(git rev-parse HEAD)"
