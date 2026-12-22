#!/usr/bin/env bash
set -euo pipefail

fail() {
	printf '%s\n' "$1" >&2
	exit 1
}

[[ $# == 1 ]] || fail 'Usage: bash .github/scripts/release-notes.sh vMAJOR.MINOR.PATCH'
[[ $(git rev-parse --is-shallow-repository) == false ]] || fail 'Use a full checkout with tags.'
git diff --quiet HEAD -- shard.yml || fail 'Commit the shard.yml version bump first.'
version=$(shards version)
tag=$1
[[ $tag == "v$version" ]] || fail "Expected v$version from shard.yml, got $tag."
existing=$(git tag --list "$tag")
[[ -z $existing ]] || fail "Tag $tag already exists."
previous=$(git describe --tags --abbrev=0 --match 'v[0-9]*' HEAD)
head=$(git rev-parse HEAD)

printf '## %s (preview)\n\nChanges since %s through %s:\n\n' "$tag" "$previous" "$head"
git log --no-merges --format='- %s (%h)' "refs/tags/$previous..$head"
