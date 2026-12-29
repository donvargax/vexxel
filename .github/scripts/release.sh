#!/usr/bin/env bash
# Releases the commit checked out: the image the run's `image` job tested (vexxel:local here), a git
# tag vX.Y.Z on that commit, and a GitHub release with notes. release.yml runs it after every check
# passed on a push to main; release-test.sh runs it against fakes.
#
# The next version, from the commits since the last tag: before 1.0.0 a feature or a breaking change
# raises the minor and anything else the patch; from 1.0.0 a breaking change raises the major, a
# feature the minor and anything else the patch.
#
# The tag is pushed before the image, so a version belongs to one commit for good. A run that stops
# after that is finished by running it again: it takes the same version.
#
# Needs: GITHUB_REPOSITORY, GH_TOKEN, a Docker login to ghcr.io, and the whole history.
set -euo pipefail

# 0.1.0 was published from this commit, without a tag.
baseline_version=0.1.0
baseline=${RELEASE_BASELINE:-05cce6d6def159f6352ca590a84fcd01236a18cc}

repository=${GITHUB_REPOSITORY:?}
image=ghcr.io/${repository,,}
sha=$(git rev-parse HEAD)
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
  if [ -n "$newest_tag" ]; then
    from=$newest_tag last=${newest_tag#v}
  else
    from=$baseline last=$baseline_version
  fi
  git log --format=%s "$from..$sha" >"$work/subjects"
  git log --format=%B "$from..$sha" >"$work/bodies"
  breaking=false feature=false
  if grep -qE '^[a-z]+(\([^)]*\))?!:' "$work/subjects" || grep -qE '^BREAKING[ -]CHANGE:' "$work/bodies"; then breaking=true; fi
  if grep -qE '^feat(\([^)]*\))?!?:' "$work/subjects"; then feature=true; fi
  IFS=. read -r major minor patch <<<"$last"
  if $breaking && [ "$major" -gt 0 ]; then
    next=v$((major + 1)).0.0
  elif $breaking || $feature; then
    next=v$major.$((minor + 1)).0
  else
    next=v$major.$minor.$((patch + 1))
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
  echo "Versions: before 1.0.0, a feature or a breaking change raises the minor number and any other"
  echo "change the patch number. From 1.0.0, a breaking change raises the major number, a feature the"
  echo "minor number and any other change the patch number."
} >"$work/notes.md"

gh release create "$next" --verify-tag --title "$next" --notes-file "$work/notes.md"
docker tag vexxel:local "$image:latest"
docker push "$image:latest"
summary "Released $next: $image:$version ($digest), also latest, from commit $sha."
