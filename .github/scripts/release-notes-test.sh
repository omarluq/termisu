#!/usr/bin/env bash
set -euo pipefail

# Simulate a version bump without changing the checkout or creating tags.
shards() { printf '%s\n' "$VERSION_FIXTURE"; }
export -f shards
preview() { bash .github/scripts/release-notes.sh "$@"; }

previous=$(git describe --tags --abbrev=0 --match 'v[0-9]*' HEAD)
export VERSION_FIXTURE=${previous#v}
if error=$(preview "$previous" 2>&1); then exit 1; fi
[[ $error == "Tag $previous already exists." ]]

VERSION_FIXTURE=999.0.0
if error=$(preview v999.0.1 2>&1); then exit 1; fi
[[ $error == 'Expected v999.0.0 from shard.yml, got v999.0.1.' ]]
notes=$(preview v999.0.0)
[[ $notes == "## v999.0.0 (preview)"*"Changes since $previous through $(git rev-parse HEAD):"* ]]
[[ $(printf '%s\n' "$notes" | grep -c '^- ') == "$(git rev-list --count --no-merges "$previous..HEAD")" ]]
