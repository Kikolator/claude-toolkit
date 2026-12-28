#!/usr/bin/env bash
# PreToolUse hook: guards merges and pushes to shared branches.
#
#   into main or master       ask the user, and refuse while a check is red
#   into dev or develop       green checks and a passed review (status nic/review)
#   into any other branch     green checks (a child PR into its project branch)
#
# "Green" means no check is red or running, and at least one test check ran. A
# repo without CI on that branch records its local run as the status nic/tests.
# This catches the normal commands. It is a guard rail, not a security boundary.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INPUT="$(cat)"

for need in jq perl; do
  command -v "$need" >/dev/null 2>&1 && continue
  case "$INPUT" in
    *"pr merge"* | *merge_pull_request* | *"git push"*)
      echo "merge-guard needs $need to check merges and pushes. Install $need first." >&2; exit 2 ;;
  esac
  exit 0
done

decide() { # decide <deny|ask> <reason>
  jq -n --arg d "$1" --arg r "$2" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'
  exit 0
}
ASK=""
ask() { [ -n "$ASK" ] || ASK="$1"; } # a later deny still wins

case "$(printf '%s' "$INPUT" | jq -r '.tool_name // empty')" in
  *merge_pull_request*) decide deny "Merge with: gh pr merge <number> --squash. That way the checks and the review are verified first." ;;
esac
CMD="$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty')"
case "$CMD" in *gh* | *git*) ;; *) exit 0 ;; esac
WORDS="$(printf '%s' "$CMD" | perl "$HERE/shell-commands.pl")" || decide deny "merge-guard could not read this command. Split it into simpler ones."

HERE_DIR="$(printf '%s' "$INPUT" | jq -r '.cwd // empty')" # empty: folder unknown
[ -d "$HERE_DIR" ] || HERE_DIR=""
SWITCHED="" # branch checked out earlier in this same command
SWITCHED_DIR=""

folder() { # folder <base> <path> -> absolute path, or nothing when unknown
  case "$2" in "~") set -- "$1" "$HOME" ;; "~/"*) set -- "$1" "$HOME/${2#\~/}" ;; esac
  case "$2" in /*) ;; *) [ -n "$1" ] || return 0; set -- "$1" "$1/$2" ;; esac
  (cd "$2" 2>/dev/null && pwd)
}
# Variables set earlier in the command. Only one plain value counts as known: a
# second value, one set in a subshell, or one read from elsewhere does not.
VARS=$'\n'"HOME=$HOME"$'\n'
forget() { VARS="${VARS}$1=?"$'\n'; }
value_of() { # value_of <name> -> its value, or fails when unknown
  local all; all="$(printf '%s' "$VARS" | grep -E "^($1|\*)=")"
  [ -n "$all" ] && [ "$all" != "$1=?" ] && [ "$(printf '%s\n' "$all" | wc -l)" -eq 1 ] && printf '%s' "${all#*=}"
}
filled_in() { # filled_in <text> -> the text with its variables filled in, or nothing
  local text="$1" name value
  while [[ "$text" =~ \$\{([A-Za-z_][A-Za-z0-9_]*)\}|\$([A-Za-z_][A-Za-z0-9_]*) ]]; do
    name="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
    value="$(value_of "$name")" || return 0
    text="${text%%"${BASH_REMATCH[0]}"*}$value${text#*"${BASH_REMATCH[0]}"}"
  done
  case "$text" in *'$'* | *'`'*) return 0 ;; esac
  printf '%s' "$text"
}
remember() { # remember <NAME=value>...
  local pair value
  shift
  for pair in "$@"; do
    case "$pair" in *+=*) forget "${pair%%+=*}"; continue ;; esac
    value="$(filled_in "${pair#*=}")"
    if [ $LEVEL -gt 0 ] || [ -z "$value" ]; then forget "${pair%%=*}"
    else VARS="${VARS}${pair%%=*}=$value"$'\n'; fi
  done
}

shared() { case "$1" in main | master | dev | develop) return 0 ;; */*) return 1 ;; *-dev) return 0 ;; esac; return 1; }

current_branch() { # current_branch <folder>
  if [ -n "$SWITCHED" ] && [ "$SWITCHED_DIR" = "$1" ]; then printf '%s' "$SWITCHED"
  elif [ -n "$1" ]; then git -C "$1" branch --show-current 2>/dev/null
  else printf '?'; fi
}

git_command() {
  local dir="$HERE_DIR" to sub="" ref branch named=0 tags=0 create=0 remote="" count=0
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      -C) to="$(filled_in "${2:-}")"; [ -z "$to" ] && dir="" || dir="$(folder "$dir" "$to")"; shift ;;
      -c | --git-dir | --work-tree | --namespace) shift ;;
      -*) ;;
      *) sub="$1"; shift; break ;;
    esac
    [ $# -gt 0 ] && shift
  done

  case "$sub" in
    checkout | switch)
      ref=""
      while [ $# -gt 0 ]; do
        case "$1" in
          --) return ;;
          -b | -B | -c | -C | --create | --orphan) create=1 ;;
          -) ref="?" ;;
          -*) ;;
          *) if [ $count -eq 0 ]; then ref="$1"; fi; count=$((count + 1)) ;;
        esac
        shift
      done
      # `git checkout main file.txt` restores a file, it doesn't switch.
      if [ -n "$ref" ] && { [ $create = 1 ] || [ $count -le 1 ]; }; then
        case "$ref" in *'$'* | *'`'*) ref="?" ;; esac
        # `git checkout app.ts` restores a file too, unless a branch has that name.
        if [ $create = 0 ] && [ "$ref" != "?" ] && [ -n "$dir" ] && git -C "$dir" rev-parse --git-dir >/dev/null 2>&1; then
          git -C "$dir" show-ref -q --verify "refs/heads/$ref" ||
            git -C "$dir" show-ref -q --verify "refs/remotes/origin/$ref" || return
        fi
        SWITCHED="$ref"; SWITCHED_DIR="$dir"
      fi
      return ;;
    push) ;;
    *) return ;;
  esac

  branch="$(current_branch "$dir")"
  for ref in "$@"; do case "$ref" in -n | --dry-run | -h | --help) return ;; esac; done
  while [ $# -gt 0 ]; do
    case "$1" in
      --all | --mirror | --branches) ask "This pushes every branch, including the shared ones." ;;
      --tags) tags=1 ;;
      -o | --push-option | --repo | --receive-pack | --exec) [ $# -gt 1 ] && shift ;;
      -*) ;;
      *)
        if [ -z "$remote" ]; then remote="$1"; shift; continue; fi
        named=1
        ref="${1#+}"; ref="${ref##*:}"; ref="${ref#refs/heads/}"
        case "$ref" in
          HEAD | @ | '$(git branch --show-current)' | '$(git rev-parse --abbrev-ref HEAD)') ref="$branch" ;;
          *'$'* | *'`'*) ref="?" ;;
        esac
        [ "$ref" != "?" ] || decide deny "Write the branch name out in the push, so it is clear where it goes."
        ! shared "$ref" || ask "This pushes straight to $ref instead of going through a pull request." ;;
    esac
    shift
  done
  [ $named = 0 ] && [ $tags = 0 ] || return
  [ "$branch" != "?" ] || decide deny "Name the remote and the branch in the push, so it is clear where it goes."
  ! shared "$branch" || ask "The current branch is $branch, so this push skips the pull request."
}

MERGES=0; PR=""; REPO=""; SQUASH=0; MERGE_DIR=""

gh_command() {
  local first="" second="" third="" repo="" squash=0 admin=0 auto=0 method="" fields=0 all=" $* " path
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      -R | --repo) repo="${2:-}"; [ $# -gt 1 ] && shift ;;
      --repo=*) repo="${1#--repo=}" ;;
      -R?*) repo="${1#-R}"; repo="${repo#=}" ;;
      --help) return ;;
      --admin) admin=1 ;;
      --auto) auto=1 ;;
      --squash) squash=1 ;;
      -X | --method) method="${2:-}"; [ $# -gt 1 ] && shift ;;
      --method=*) method="${1#--method=}" ;;
      -X?*) method="${1#-X}" ;;
      -f | -F | --field | --raw-field | --input) fields=1; [ $# -gt 1 ] && shift ;;
      -b | --body | --body-file | -t | --subject | --match-head-commit | -A | --author-email | -H | --header | -q | --jq | --template | --hostname | -p | --preview | --cache)
        [ $# -gt 1 ] && shift ;;
      --*) ;;
      -*) case "$1" in *s*) squash=1 ;; esac ;;
      *) if [ -z "$first" ]; then first="$1"; elif [ -z "$second" ]; then second="$1"; elif [ -z "$third" ]; then third="$1"; fi ;;
    esac
    shift
  done

  if [ "$first" = api ]; then
    case "$all" in *mergePullRequest* | *enablePullRequestAutoMerge*) decide deny "Merge with: gh pr merge <number> --squash, not through the API." ;; esac
    [ -n "$method" ] || { [ $fields = 1 ] && method=POST || method=GET; }
    case "$method" in GET | get | HEAD) return ;; esac
    path="${second%%\?*}"
    case "$path" in
      */pulls/*/merge | */merges | */merge-upstream) decide deny "Merge with: gh pr merge <number> --squash, not through the API." ;;
      */git/refs/heads/*) ! shared "${path##*/git/refs/heads/}" || ask "This moves a shared branch through the API." ;;
    esac
    return
  fi
  [ "$first $second" = "pr merge" ] || return

  MERGES=$((MERGES + 1))
  [ $MERGES -eq 1 ] || decide deny "Merge one pull request per command."
  [ $admin = 0 ] || decide deny "--admin skips the required checks. Get the checks green instead."
  [ $auto = 0 ] || decide deny "Wait for the checks, then merge without --auto."
  printf '%s' "$third" | grep -qE '^(https://[^[:space:]]+/pull/)?[0-9]+$' ||
    decide deny "Give the pull request number: gh pr merge <number> --squash."
  PR="$third"; REPO="$repo"; SQUASH=$squash; MERGE_DIR="$HERE_DIR"
}

BEFORE="" # for cd -
OUTER=(); LEVEL=0 # folders to go back to when a subshell ends
while IFS= read -r line; do
  [ -n "$line" ] || continue
  IFS=$'\x1f' read -r -a w <<<"$line"
  case "${w[0]}" in
    "(") OUTER[LEVEL]="$HERE_DIR"; LEVEL=$((LEVEL + 1)) ;;
    ")") if [ $LEVEL -gt 0 ]; then LEVEL=$((LEVEL - 1)); HERE_DIR="${OUTER[LEVEL]}"; fi ;;
    cd | pushd)
      went="$HERE_DIR"
      case "${w[1]:-$HOME}" in
        -) HERE_DIR="$BEFORE" ;;
        '$(git rev-parse --show-toplevel)') HERE_DIR="$([ -z "$HERE_DIR" ] || git -C "$HERE_DIR" rev-parse --show-toplevel 2>/dev/null)" ;;
        *)
          to="$(filled_in "${w[1]:-$HOME}")"
          if [ -n "$to" ]; then HERE_DIR="$(folder "$HERE_DIR" "$to")"; else HERE_DIR=""; fi ;;
      esac
      BEFORE="$went" ;;
    popd) HERE_DIR="" ;;
    =) remember "${w[@]}" ;;
    for | select | read | unset | mapfile | readarray | getopts | printf)
      for name in "${w[@]:1}"; do [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && forget "$name"; done ;;
    . | source) forget "*" ;;
    git) git_command "${w[@]}" ;;
    gh) gh_command "${w[@]}" ;;
  esac
done <<<"$WORDS"

if [ $MERGES = 0 ]; then
  [ -z "$ASK" ] || decide ask "$ASK"
  exit 0
fi

set -- pr view "$PR" --json state,isDraft,baseRefName,headRefOid,statusCheckRollup
if [ -n "$REPO" ]; then set -- "$@" -R "$REPO"
elif [ -n "$MERGE_DIR" ]; then cd "$MERGE_DIR" || exit 2
else
  case "$PR" in
    https*) ;;
    *) decide deny "Name the repo with -R owner/name, because the command changes to a folder that can't be checked." ;;
  esac
fi
INFO="$(gh "$@" 2>/dev/null)" && [ -n "$INFO" ] || decide deny "Could not read pull request $PR, so its checks are unknown."

# One line per check: <green|skipped|running|red> <name>. A cancelled run doesn't
# count when the same check ran again later.
CHECKS="$(printf '%s' "$INFO" | jq -r '
  [.statusCheckRollup[]?] as $all | $all[] | . as $c |
  if .__typename == "StatusContext" then
    (if .state == "SUCCESS" then "green" elif (.state == "PENDING" or .state == "EXPECTED") then "running" else "red" end) + " " + .context
  elif .conclusion == "CANCELLED" and any($all[]; .name == $c.name and .workflowName == $c.workflowName and .conclusion != "CANCELLED" and (.startedAt // "") > ($c.startedAt // "")) then empty
  else
    (if .status != "COMPLETED" then "running"
     elif .conclusion == "SUCCESS" then "green"
     elif (.conclusion == "NEUTRAL" or .conclusion == "SKIPPED") then "skipped"
     else "red" end) + " " + .name
  end')" || decide deny "Could not read the checks of pull request $PR."
REVIEW="$(printf '%s\n' "$CHECKS" | awk '$2 == "nic/review" {print $1}' | tail -1)"
OTHER="$(printf '%s\n' "$CHECKS" | awk 'NF && $2 != "nic/review"')"
names() { printf '%s\n' "$OTHER" | sed -n "s/^$1 //p" | paste -sd, - | sed 's/,/, /g'; }

BASE="$(printf '%s' "$INFO" | jq -r .baseRefName)"
[ "$(printf '%s' "$INFO" | jq -r .isDraft)" = false ] || decide deny "Pull request $PR is a draft."
RED="$(names red)";         [ -z "$RED" ] || decide deny "Red checks on $PR: $RED."
RUNNING="$(names running)"; [ -z "$RUNNING" ] || decide deny "Checks still running on $PR: $RUNNING."

case "$BASE" in
  main | master) decide ask "Merges $PR into $BASE, the release branch." ;;
esac

# A green deploy preview says nothing about the tests. The job name decides, or
# the workflow name when no job is named after tests.
printf '%s' "$INFO" | jq -e '
  def tests: test("(^|[^a-z])(ci|tests?|units?|e2e|gate|verify|quality|vitest|jest|pytest|playwright|cypress)([^a-z]|$)"; "i");
  def green: .conclusion == "SUCCESS" or .state == "SUCCESS";
  [.statusCheckRollup[]? | {name: (.name // .context // ""), workflow: (.workflowName // ""), green: green}] as $all
  | any($all[]; .green and (.name | tests))
    or ((any($all[]; .name | tests) | not) and any($all[]; .green and (.workflow | tests)))' >/dev/null ||
  decide deny "No check named after tests passed on $PR. Run the full suite and record it with record-status.sh tests."
[ "$SQUASH" = 1 ] || decide deny "Squash merge into $BASE: add --squash."

if shared "$BASE"; then
  [ "$REVIEW" = green ] || decide deny "No passed review on the latest commit of $PR. Review it, fix the findings, then record it with record-status.sh review."
else
  [ "$REVIEW" != red ] || decide deny "The review of $PR has open findings."
fi
[ -z "$ASK" ] || decide ask "$ASK"
exit 0
