#!/usr/bin/env bash
# Releases the commit checked out: the image the run's `image` job tested (vexxel:local here), a git
# tag vX.Y.Z on that commit, and a GitHub release with notes. release.yml runs it after every check
# passed on a push to main; release-test.sh runs it against fakes.
#
# git-cliff chooses the next version from the commits since the last tag, by cliff.toml. When none of
# them calls for a release, nothing is published.
#
# The tag is pushed before the image, so a version belongs to one commit for good. A run that stops
# after that is finished by running it again: it takes the same version.
#
# Needs: git-cliff, GITHUB_REPOSITORY, GH_TOKEN, a Docker login to ghcr.io, and the whole history.
set -euo pipefail

# 0.1.0 was published from this commit, without a tag.
baseline_version=0.1.0
baseline=${RELEASE_BASELINE:-05cce6d6def159f6352ca590a84fcd01236a18cc}

repository=${GITHUB_REPOSITORY:?}
image=ghcr.io/${repository,,}
sha=$(git rev-parse HEAD)
config=$(cd "$(dirname "$0")/../.." && pwd)/cliff.toml
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
summary() { echo "$*" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"; }
# Of the names on standard input, the versions' tags, oldest first.
versions() { sed -n '/^v[0-9]\+\.[0-9]\+\.[0-9]\+$/p' | sort -V; }

git fetch -q --tags origin
# The releases people can see, as their tags.
gh api --paginate "repos/$repository/releases" --jq '.[] | select(.draft | not) | .tag_name' >"$work/releases"
published=$(versions <"$work/releases")
newest_tag=$(git tag | versions | tail -n 1)
newest_published=$(tail -n 1 <<<"$published")
own=$(git tag --points-at "$sha" | versions | tail -n 1)

if [ -n "$own" ] && grep -qxF "$own" <<<"$published"; then
  # Released already. latest is put right if it is still this release's turn: the run that made
  # the release may have stopped before moving it.
  if [ "$own" != "$newest_published" ]; then
    summary "$sha is released as $own, and $newest_published is newer: nothing to do."
    exit 0
  fi
  docker pull -q "$image:${own#v}"
  docker tag "$image:${own#v}" "$image:latest"
  docker push "$image:latest"
  summary "$sha is released as $own already: latest is that image."
  exit 0
fi

if [ -n "$own" ]; then
  if [ "$own" != "$newest_tag" ]; then
    summary "$sha is tagged $own but not released, and $newest_tag is newer: nothing to do."
    exit 0
  fi
  next=$own
else
  containing=$(git tag --contains "$sha" | versions | head -n 1)
  if [ -n "$containing" ]; then
    summary "$sha is part of the newer $containing: nothing to do."
    exit 0
  fi
  last=$newest_tag
  if [ -z "$last" ]; then
    # git-cliff counts from a tag, and 0.1.0 has none: this one is never pushed.
    last=v$baseline_version
    git tag "$last" "$baseline"
  fi
  next=$(git-cliff --config "$config" --bumped-version)
  if [ "$next" = "$last" ]; then
    summary "No commit since $last calls for a release: nothing is published."
    exit 0
  fi
fi
version=${next#v}

# The notes cover everything since the last release people can see, a version that was tagged but
# never released included.
since=${newest_published:-$baseline}
: >"$work/breaking" && : >"$work/features" && : >"$work/fixes" && : >"$work/other"
while read -r commit; do
  subject=$(git log -1 --format=%s "$commit")
  if [[ $subject =~ ^[a-z]+(\([^\)]*\))?!: ]] || git log -1 --format=%B "$commit" | grep -E '^BREAKING[ -]CHANGE:' >/dev/null; then
    group=breaking
  elif [[ $subject =~ ^feat(\([^\)]*\))?: ]]; then
    group=features
  elif [[ $subject =~ ^fix(\([^\)]*\))?: ]]; then
    group=fixes
  else
    group=other
  fi
  echo "- $subject (${commit:0:7})" >>"$work/$group"
done < <(git log --no-merges --format=%H "$since..$sha")

if [ -z "$own" ]; then
  git tag "$next" "$sha"
  git push -q origin "refs/tags/$next"
fi

docker tag vexxel:local "$image:$version"
docker push "$image:$version" | tee "$work/push"
digest=$(sed -n 's/.*digest: \(sha256:[0-9a-f]*\).*/\1/p' "$work/push" | tail -n 1)

{
  echo "Image: \`$image:$version\`"
  echo
  echo "Digest: \`$digest\`"
  echo
  echo "Built and tested from commit $sha."
  for group in 'breaking:Breaking changes' 'features:Features' 'fixes:Fixes' 'other:Other changes'; do
    if [ -s "$work/${group%%:*}" ]; then
      printf '\n## %s\n\n' "${group#*:}"
      cat "$work/${group%%:*}"
    fi
  done
  printf '\n---\n\n'
  echo "Versions: before 1.0.0, a feature or a breaking change raises the minor number. From 1.0.0, a"
  echo "breaking change raises the major number and a feature the minor number. A fix, a performance"
  echo "change, a refactor or a revert raises the patch number. Other changes make no release."
} >"$work/notes.md"

gh release create "$next" --verify-tag --title "$next" --notes-file "$work/notes.md"
docker tag vexxel:local "$image:latest"
docker push "$image:latest"
summary "Released $next: $image:$version ($digest), also latest, from commit $sha."
