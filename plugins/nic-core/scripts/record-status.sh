#!/usr/bin/env bash
# Records evidence on the current commit as a GitHub commit status, where the
# merge guard, people and other tools can all read it.
#
# partial is for a child PR whose other suites only run in CI. The guard accepts it
# into a project branch, never into dev or main.
#
# Usage: record-status.sh <tests|partial|review> <success|failure> "<what was checked>"
set -euo pipefail

KIND="${1:-}"; STATE="${2:-}"; WHAT="${3:-}"
case "$KIND" in tests | partial | review) ;; *) echo "First argument: tests, partial or review" >&2; exit 1 ;; esac
case "$STATE" in success | failure) ;; *) echo "Second argument: success or failure" >&2; exit 1 ;; esac
[ -n "$WHAT" ] || { echo "Third argument: what was checked, with counts" >&2; exit 1; }

[ -z "$(git status --porcelain)" ] || { echo "Commit or stash first: the status must describe exactly what is pushed." >&2; exit 1; }
SHA="$(git rev-parse HEAD)"
git fetch -q origin
UP="$(git rev-parse -q --verify "refs/remotes/origin/$(git branch --show-current)" || git rev-parse -q --verify '@{upstream}' || true)"
[ "$SHA" = "$UP" ] || { echo "Push first: HEAD is not the tip of its remote branch." >&2; exit 1; }

gh api "repos/{owner}/{repo}/statuses/$SHA" -f state="$STATE" -f context="nic/$KIND" \
  -f description="$(printf '%s' "$WHAT" | cut -c1-140)" --jq '"\(.context): \(.state) on '"${SHA:0:7}"'"'
