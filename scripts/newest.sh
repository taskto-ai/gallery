#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'TEXT'
Refuses unless the commit of this workflow run is still the newest on main.

  scripts/newest.sh

It runs in GitHub Actions, right before a deployment too: running only that job again for an
older commit would put an older release online.
TEXT
}

if [ $# -ne 0 ]; then
  usage >&2
  exit 1
fi
. "$(cd "$(dirname "$0")" && pwd)/common.sh"
head=$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/main" --jq .object.sha) || refuse "main's newest commit can't be read"
[ "$head" = "$GITHUB_SHA" ] || refuse "main has moved on to $head: nothing was published from $GITHUB_SHA"
echo "$GITHUB_SHA is the newest commit on main"
