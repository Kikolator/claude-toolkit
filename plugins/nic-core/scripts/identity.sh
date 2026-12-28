#!/usr/bin/env bash
# Prints which accounts and projects this checkout is connected to. Read only.
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "Not in a git repository" >&2; exit 1; }
cd "$ROOT" || exit 1

line() { printf '%-18s %s\n' "$1" "${2:-not found}"; }
line "GitHub account" "$(gh api user --jq .login 2>/dev/null)"
line "Repository" "$(gh repo view --json nameWithOwner,defaultBranchRef --jq '.nameWithOwner + " (default branch: " + .defaultBranchRef.name + ")"' 2>/dev/null)"
line "Commit author" "$(git config user.name) <$(git config user.email)>"

# Links are gitignored, so a worktree reads them from the main checkout.
MAIN="$(cd "$(git rev-parse --git-common-dir)/.." && pwd)"
for dir in "$ROOT" "$MAIN"; do
  FOUND="$(find "$dir" -maxdepth 5 \( -name node_modules -o -name .git -o -name worktrees \) -prune -o \
    \( -path '*/supabase/.temp/project-ref' -o -path '*/.vercel/project.json' \) -print 2>/dev/null)"
  [ -n "$FOUND" ] && break
done
printf '%s\n' "$FOUND" | while IFS= read -r f; do
  case "$f" in
    */project-ref) line "Supabase project" "$(cat "$f") (${f#"$dir"/})" ;;
    */project.json) line "Vercel project" "$(sed -nE 's/.*"projectName": *"([^"]*)".*/\1/p' "$f") (${f#"$dir"/})" ;;
  esac
done
