#!/usr/bin/env bash
# One worktree per issue, so parallel sessions never share a folder.
#
#   worktree.sh start <branch> [base]   Create .claude/worktrees/<branch>, or find it
#                                       again. Starts from the latest development
#                                       branch. The last line printed is the folder.
#   worktree.sh finish <branch>         Remove the folder and the local branch, only
#                                       when its PR is merged and nothing is unsaved.
set -euo pipefail

die() { echo "$1" >&2; exit 1; }
CMD="${1:-}"; BRANCH="${2:-}"; BASE="${3:-}"
[ -n "$BRANCH" ] || die "Usage: worktree.sh start <branch> [base] | finish <branch>"
case "$BRANCH" in main | master | dev | develop) die "$BRANCH is a shared branch. Give the issue its own." ;; esac

HERE="$(git rev-parse --show-toplevel 2>/dev/null)" || die "Not in a git repository"
MAIN="$(git worktree list --porcelain | sed -n '1s/^worktree //p')"
git() { command git -C "$MAIN" "$@"; }

# The folder that has this branch checked out, if any.
folder_of() {
  git worktree list --porcelain | awk -v b="branch refs/heads/$1" '/^worktree /{p=substr($0,10)} $0==b{print p}'
}

start() {
  local path upstream="" lock="" dir rel
  path="$(folder_of "$BRANCH")"
  [ "$path" != "$MAIN" ] || die "$BRANCH is checked out in the main folder. Switch that folder to another branch, or use another name."
  if [ -n "$path" ]; then echo "Already there:"; echo "$path"; return; fi

  path="$MAIN/.claude/worktrees/${BRANCH//\//-}"
  [ ! -e "$path" ] || die "$path exists, but has another branch."
  git fetch -q --prune origin || die "Could not fetch origin, so the branch might start from old code."
  if [ -z "$BASE" ]; then
    for BASE in dev develop; do git rev-parse -q --verify "refs/remotes/origin/$BASE" >/dev/null && break; BASE=""; done
    [ -n "$BASE" ] || BASE="$(git symbolic-ref -q --short refs/remotes/origin/HEAD | sed 's|^origin/||')" || true
    BASE="${BASE:-main}"
  fi
  # Keep the worktrees out of `git status` in repos that don't ignore them.
  if ! git check-ignore -q "$path"; then
    rel="$(git rev-parse --path-format=absolute --git-common-dir)/info"
    mkdir -p "$rel"; echo ".claude/worktrees/" >>"$rel/exclude"
  fi

  if git rev-parse -q --verify "refs/heads/$BRANCH" >/dev/null; then git worktree add -q "$path" "$BRANCH"
  elif git rev-parse -q --verify "refs/remotes/origin/$BRANCH" >/dev/null; then git worktree add -q --track -b "$BRANCH" "$path" "origin/$BRANCH"
  else git worktree add -q --no-track -b "$BRANCH" "$path" "origin/$BASE"; fi
  echo "$BRANCH is $(command git -C "$path" rev-list --count "HEAD..origin/$BASE") commits behind origin/$BASE"

  # Gitignored files a checkout needs to run. Existing files are never replaced.
  git ls-files -z -o -i --exclude-standard --directory | while IFS= read -r -d '' rel; do
    case "$rel" in */ | *node_modules/*) continue ;; esac
    case "${rel##*/}" in .env | .env.*) ;; *) continue ;; esac
    [ -d "$(dirname "$path/$rel")" ] && [ ! -e "$path/$rel" ] || continue
    cp "$MAIN/$rel" "$path/$rel"; echo "Copied $rel"
  done

  for lock in package-lock.json pnpm-lock.yaml yarn.lock bun.lock bun.lockb ""; do [ -z "$lock" ] || [ ! -f "$path/$lock" ] || break; done
  if [ -n "$lock" ]; then
    if [ -d "$MAIN/node_modules" ] && cmp -s "$MAIN/$lock" "$path/$lock"; then
      # Copy-on-write where the disk supports it: no extra space, seconds instead of minutes.
      find "$MAIN" -maxdepth 4 \( -name .git -o -path "$MAIN/.claude" \) -prune -o -type d -name node_modules -prune -print |
        while IFS= read -r dir; do
          rel="${dir#"$MAIN"/}"
          [ -d "$(dirname "$path/$rel")" ] || continue
          cp -cR "$dir" "$path/$rel" 2>/dev/null || cp -R --reflink=auto "$dir" "$path/$rel" 2>/dev/null || cp -R "$dir" "$path/$rel"
        done
      echo "Copied the installed dependencies"
    else
      case "$lock" in package-lock.json) lock=npm ;; pnpm*) lock=pnpm ;; yarn*) lock=yarn ;; *) lock=bun ;; esac
      echo "Dependencies differ from the main folder. Run this first: $lock install"
    fi
  fi
  echo "$path"
}

finish() {
  local path tip merged
  path="$(folder_of "$BRANCH")"
  [ -n "$path" ] || die "No worktree has $BRANCH."
  [ "$path" != "$MAIN" ] || die "$BRANCH is in the main folder, which is not a worktree."
  [ "$HERE" != "$path" ] || die "This session is in that folder. Leave it first (ExitWorktree with keep, or cd to $MAIN)."
  [ -z "$(command git -C "$path" status --porcelain)" ] || die "$path has uncommitted work."
  tip="$(git rev-parse "refs/heads/$BRANCH")"
  merged="$(cd "$MAIN" && gh pr list --head "$BRANCH" --state merged --json headRefOid --jq '.[].headRefOid')" || die "Could not read the pull requests."
  # A squash merge leaves no trace in git, so compare with the commit the PR merged.
  printf '%s\n' "$merged" | grep -qx "$tip" || die "No merged pull request has the latest commit of $BRANCH."
  git worktree remove "$path"
  git branch -q -D "$BRANCH"
  echo "Removed $path and $BRANCH"
}

case "$CMD" in start) start ;; finish) finish ;; *) die "First argument: start or finish" ;; esac
