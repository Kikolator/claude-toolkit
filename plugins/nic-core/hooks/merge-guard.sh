#!/usr/bin/env bash
# PreToolUse hook: guards merges and pushes to shared branches.
#
#   into main or master       ask the user, and refuse while a check is red
#   into dev or develop       green checks and a passed review (status nic/review)
#   into any other branch     green checks (a child PR into its project branch)
#
# "Green" means every reported check passed and there is at least one. A repo
# without CI on that branch can record its local run as the status nic/tests.
# This catches the normal commands. It is a guard rail, not a security boundary.
set -uo pipefail

INPUT="$(cat)"

decide() { # decide <deny|ask> <reason>
  jq -n --arg d "$1" --arg r "$2" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'
  exit 0
}

if ! command -v jq >/dev/null 2>&1; then
  case "$INPUT" in
    *"pr merge"* | *merge_pull_request* | *"git push"*)
      echo "merge-guard needs jq to check merges and pushes. Install jq first." >&2; exit 2 ;;
  esac
  exit 0
fi

TOOL="$(printf '%s' "$INPUT" | jq -r '.tool_name // empty')"
case "$TOOL" in
  *merge_pull_request*) decide deny "Merge with: gh pr merge <number> --squash. That way the checks and the review are verified first." ;;
esac

CMD="$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty')"
DIR="$(printf '%s' "$INPUT" | jq -r '.cwd // empty')"
case "$CMD" in *gh* | *git*) ;; *) exit 0 ;; esac
[ -d "$DIR" ] && cd "$DIR"

# Commands that start at a command position: line start, after ; & | ( or a
# shell -c quote, with optional VAR=value in front.
START="(^|[;&|(]|-c[[:space:]]+[\"'])[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*"
segments() { printf '%s\n' "$CMD" | grep -oE "${START}$1([[:space:]][^;&|]*)?\$|${START}$1[[:space:]][^;&|]*|${START}$1[;&|]"; }

# The API route skips every check below.
if segments 'gh[[:space:]]+api' | grep -qE 'pulls/[^/[:space:]]+/merge'; then
  decide deny "Merge with: gh pr merge <number> --squash, not through the API."
fi

# Pushes straight to a shared branch.
PUSHES="$(segments 'git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+push')"
if [ -n "$PUSHES" ]; then
  if printf '%s\n' "$PUSHES" | grep -qE '[[:space:]:+](refs/heads/)?(main|master|dev|develop)([[:space:]"'\'']|$)'; then
    decide ask "This pushes straight to a shared branch instead of going through a pull request."
  fi
  # No branch named: git pushes the current one.
  if printf '%s\n' "$PUSHES" | grep -qE 'push([[:space:]]+-[^[:space:]]+)*([[:space:]]+[A-Za-z0-9_.-]+)?[[:space:]]*$'; then
    case "$(git branch --show-current 2>/dev/null)" in
      main | master | dev | develop) decide ask "The current branch is shared, so this push skips the pull request." ;;
    esac
  fi
fi

MERGES="$(segments 'gh[[:space:]]+pr[[:space:]]+merge')"
[ -n "$MERGES" ] || exit 0

[ "$(printf '%s\n' "$MERGES" | wc -l)" -eq 1 ] || decide deny "Merge one pull request per command."
case "$MERGES" in
  *--admin*) decide deny "--admin skips the required checks. Get the checks green instead." ;;
  *--auto*) decide deny "Wait for the checks, then merge without --auto." ;;
esac

PR="$(printf '%s' "$MERGES" | grep -oE 'merge[[:space:]]+(https://[^[:space:]]+/pull/)?[0-9]+([[:space:]]|$)' | grep -oE '(https://[^[:space:]]+)?[0-9]+[[:space:]]*$' | tr -d '[:space:]')"
[ -n "$PR" ] || decide deny "Put the pull request number right after merge: gh pr merge <number> --squash."

REPO="$(printf '%s' "$MERGES" | grep -oE '(-R|--repo)[[:space:]=]+[^[:space:]]+' | head -1 | sed -E 's/^(-R|--repo)[[:space:]=]+//' | tr -d "\"'")"
if [ -z "$REPO" ] && ! printf '%s' "$PR" | grep -q '^https'; then
  if printf '%s\n' "$CMD" | grep -qE "${START}(cd|pushd)[[:space:]]"; then
    decide deny "Name the repo with -R owner/name when the command also changes folder."
  fi
fi

set -- pr view "$PR" --json state,isDraft,baseRefName,headRefOid,statusCheckRollup
[ -n "$REPO" ] && set -- "$@" -R "$REPO"
INFO="$(gh "$@" 2>/dev/null)" && [ -n "$INFO" ] || decide deny "Could not read pull request $PR, so its checks are unknown."

# One line per check: <green|running|red> <name>. nic/review is handled apart.
CHECKS="$(printf '%s' "$INFO" | jq -r '.statusCheckRollup[]? |
  if .__typename == "StatusContext" then
    (if .state == "SUCCESS" then "green" elif (.state == "PENDING" or .state == "EXPECTED") then "running" else "red" end) + " " + .context
  else
    (if .status != "COMPLETED" then "running"
     elif (.conclusion == "SUCCESS" or .conclusion == "NEUTRAL" or .conclusion == "SKIPPED") then "green"
     else "red" end) + " " + .name
  end')"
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

[ -n "$OTHER" ] || decide deny "No checks on $PR. Run the full suite and record it with record-status.sh tests."
printf '%s' "$MERGES" | grep -qE '[[:space:]](--squash|-[a-z]*s[a-z]*)([[:space:]]|$)' || decide deny "Squash merge into $BASE: add --squash."

case "$BASE" in
  dev | develop | *-dev)
    [ "$REVIEW" = green ] || decide deny "No passed review on the latest commit of $PR. Review it, fix the findings, then record it with record-status.sh review." ;;
  *) [ "$REVIEW" != red ] || decide deny "The review of $PR has open findings." ;;
esac
exit 0
