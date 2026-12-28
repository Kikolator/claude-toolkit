#!/usr/bin/env bash
# One worktree per issue, so parallel sessions never share a folder.
#
#   worktree.sh start <branch> [base]   Create .claude/worktrees/<branch> ready to run,
#                                       or find it again. Starts from the latest
#                                       development branch, or from [base] on origin.
#                                       The last line printed is the folder.
#   worktree.sh finish <branch>         Remove the folder and the local branch, only when
#                                       its PR is merged and nothing would be lost.
#   worktree.sh unmerged <folder>       List files under <folder>, such as migrations,
#                                       that a worktree has and the development branch
#                                       doesn't, committed or not.
set -euo pipefail

die() { echo "$1" >&2; exit 1; }
CMD="${1:-}"; BRANCH="${2:-}"; BASE="${3:-}"
[ -n "$BRANCH" ] || die "Usage: worktree.sh start <branch> [base] | finish <branch> | unmerged <folder>"

HERE="$(git rev-parse --show-toplevel 2>/dev/null)" || die "Not in a git repository"
MAIN="$(git worktree list --porcelain | sed -n '1s/^worktree //p')"
main() { git -C "$MAIN" "$@"; }

main worktree prune # forget folders that were deleted by hand

# The folder that has this branch checked out, if any.
folder_of() {
  main worktree list --porcelain | awk -v b="branch refs/heads/$1" '/^worktree /{p=substr($0,10)} $0==b{print p}'
}
has() { main rev-parse -q --verify "$1^{commit}" >/dev/null; }

development_branch() {
  local b
  for b in dev develop; do if has "refs/remotes/origin/$b"; then echo "$b"; return; fi; done
  b="$(main symbolic-ref -q --short refs/remotes/origin/HEAD || true)"
  b="${b#origin/}"; echo "${b:-main}"
}

# Bring in commits that another session or machine pushed to this branch.
sync() {
  local path="$1" behind ahead
  has "refs/remotes/origin/$BRANCH" || return 0
  behind="$(git -C "$path" rev-list --count "HEAD..origin/$BRANCH")"
  ahead="$(git -C "$path" rev-list --count "origin/$BRANCH..HEAD")"
  [ "$behind" != 0 ] || return 0
  if [ "$ahead" = 0 ] && git -C "$path" merge -q --ff-only "origin/$BRANCH" >/dev/null 2>&1; then
    echo "Pulled $behind commits from origin/$BRANCH"
  else
    echo "WARNING: origin/$BRANCH has $behind commits that this folder doesn't. Merge them before you start."
  fi
}

copy() { # copy <from> <to>, copy-on-write where the disk supports it
  local how
  for how in -cR "-R --reflink=auto" -R; do
    # shellcheck disable=SC2086
    if cp $how "$1" "$2" 2>/dev/null; then return 0; fi
    rm -rf "$2" # a partial copy would make the next attempt nest inside it
  done
  return 1
}

# Everything a fresh checkout lacks because git ignores it.
prepare() {
  local path="$1" rel dir install=""
  main ls-files -z -o -i --exclude-standard --directory | while IFS= read -r -d '' rel; do
    rel="${rel%/}"
    case "$rel" in *node_modules/*) continue ;; esac
    case "/$rel" in
      */.env | */.env.* | */supabase/.temp | */.vercel) ;; # settings and project links
      *) continue ;;
    esac
    [ -d "$(dirname "$path/$rel")" ] && [ ! -e "$path/$rel" ] || continue
    copy "$MAIN/$rel" "$path/$rel" || die "Could not copy $rel"
    echo "Copied $rel"
  done

  if [ -f "$path/package-lock.json" ]; then install="npm install --no-audit --no-fund"
  elif [ -f "$path/pnpm-lock.yaml" ]; then install="pnpm install"
  elif [ -f "$path/yarn.lock" ]; then install="yarn install"
  elif [ -f "$path/bun.lock" ] || [ -f "$path/bun.lockb" ]; then install="bun install"; fi
  [ -n "$install" ] || return 0
  # A head start only. The install corrects what is outdated and sets up git hooks.
  find "$MAIN" -maxdepth 4 \( -name .git -o -path "$MAIN/.claude" \) -prune -o -type d -name node_modules -prune -print |
    while IFS= read -r dir; do
      rel="${dir#"$MAIN"/}"
      [ -d "$(dirname "$path/$rel")" ] && [ ! -e "$path/$rel" ] || continue
      copy "$dir" "$path/$rel" || true
    done
  (cd "$path" && $install) >&2 || die "\`$install\` failed in $path. Fix that, then run start again."
  echo "Installed the dependencies"
}

start() {
  local path exclude done_file
  case "$BRANCH" in main | master | dev | develop) die "$BRANCH is a shared branch. Give the issue its own." ;; esac
  main fetch -q --prune origin || die "Could not fetch origin, so the branch might start from old code."
  BASE="${BASE:-$(development_branch)}"
  has "refs/remotes/origin/$BASE" || die "origin/$BASE doesn't exist. Push it first."

  path="$(folder_of "$BRANCH")"
  [ "$path" != "$MAIN" ] || die "$BRANCH is checked out in the main folder. Switch that folder to another branch, or use another name."
  if [ -z "$path" ]; then
    path="$MAIN/.claude/worktrees/${BRANCH//\//-}"
    [ ! -e "$path/.git" ] || die "$path now has $(git -C "$path" branch --show-current) checked out. Continue there with that branch."
    [ ! -e "$path" ] || die "$path exists, but isn't a worktree. Look at what is in it and move it away first."
    # Keep the worktrees out of `git status` in repos that don't ignore them.
    if ! main check-ignore -q "$path"; then
      exclude="$(main rev-parse --path-format=absolute --git-common-dir)/info/exclude"
      mkdir -p "$(dirname "$exclude")"; touch "$exclude"
      [ -z "$(tail -c1 "$exclude")" ] || echo >>"$exclude"
      echo ".claude/worktrees/" >>"$exclude"
    fi
    if has "refs/heads/$BRANCH"; then main worktree add -q "$path" "$BRANCH"
    elif has "refs/remotes/origin/$BRANCH"; then main worktree add -q --track -b "$BRANCH" "$path" "origin/$BRANCH"
    else main worktree add -q --no-track -b "$BRANCH" "$path" "origin/$BASE"; fi
  fi
  sync "$path"
  echo "$BRANCH is $(git -C "$path" rev-list --count "HEAD..origin/$BASE") commits behind origin/$BASE"

  # Written last, so a start that was cut off is finished by the next one.
  done_file="$(git -C "$path" rev-parse --absolute-git-dir)/nic-core-ready"
  if [ ! -e "$done_file" ]; then prepare "$path"; touch "$done_file"; fi
  echo "$path"
}

# Ignored files that would be gone for good: not generated, and not in the main folder.
only_here() {
  local path="$1" rel
  git -C "$path" ls-files -z -o -i --exclude-standard --directory | while IFS= read -r -d '' rel; do
    case "/${rel%/}" in
      */node_modules | */node_modules/* | */.next | */.turbo | */.expo | */dist | */build | */out | */coverage) continue ;;
      */.cache | */playwright-report | */test-results | */__pycache__ | */supabase/.temp | */supabase/.branches | */.vercel) continue ;;
      */next-env.d.ts | *.tsbuildinfo | */.DS_Store) continue ;;
    esac
    diff -rq "$path/$rel" "$MAIN/$rel" >/dev/null 2>&1 || echo "  $rel"
  done
}

finish() {
  local path tip merged lost
  has "refs/heads/$BRANCH" || die "There is no local branch $BRANCH."
  path="$(folder_of "$BRANCH")"
  [ "$path" != "$MAIN" ] || die "$BRANCH is in the main folder, which is not a worktree."
  if [ -n "$path" ]; then
    [ "$HERE" != "$path" ] || die "This session is in that folder. Leave it first (ExitWorktree with keep, or cd to $MAIN)."
    [ -z "$(git -C "$path" status --porcelain)" ] || die "$path has uncommitted work."
  fi
  tip="$(main rev-parse "refs/heads/$BRANCH")"
  merged="$(cd "$MAIN" && gh pr list --head "$BRANCH" --state merged --json headRefOid --jq '.[].headRefOid')" || die "Could not read the pull requests."
  # A squash merge leaves no trace in git, so compare with the commit the PR merged.
  printf '%s\n' "$merged" | grep -qx "$tip" || die "No merged pull request has the latest commit of $BRANCH."
  if [ -n "$path" ]; then
    lost="$(only_here "$path")"
    [ -z "$lost" ] || die "These ignored files are only in $path. Save what matters in $MAIN, delete the rest, then run this again:
$lost"
    if ! main worktree remove "$path"; then
      main worktree prune
      main branch -q -D "$BRANCH" 2>/dev/null || true
      die "Not everything in $path could be deleted. The work is merged, so stop what still uses the folder and delete it by hand."
    fi
  fi
  main branch -q -D "$BRANCH"
  echo "Removed ${path:+$path and }$BRANCH"
}

unmerged() {
  local folder="${BRANCH%/}" base path file
  main fetch -q --prune origin || die "Could not fetch origin."
  base="origin/$(development_branch)"
  main worktree list --porcelain | sed -n 's/^worktree //p' | while IFS= read -r path; do
    [ -d "$path/$folder" ] || continue
    (cd "$path" && git ls-files -c -o --exclude-standard -- "$folder") | sort -u | while IFS= read -r file; do
      [ -e "$path/$file" ] || continue
      main cat-file -e "$base:$file" 2>/dev/null || echo "$file ($(git -C "$path" branch --show-current), $path)"
    done
  done
}

case "$CMD" in start) start ;; finish) finish ;; unmerged) unmerged ;; *) die "First argument: start, finish or unmerged" ;; esac
