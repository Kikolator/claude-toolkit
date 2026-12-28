#!/usr/bin/env bash
# Stop hook: Claude can't finish while the project's tests are red or skipped.
#
# A project opts in with a `gate` script in package.json, or an executable
# scripts/gate for other stacks. The gate only runs when the code changed since
# it was last green. After three red attempts, or when Claude's message has a
# line starting "NEEDS YOU:", the turn ends so the user can look.
set -uo pipefail
MAX=3

command -v jq >/dev/null 2>&1 || exit 0
INPUT="$(cat)"
field() { printf '%s' "$INPUT" | jq -r "$1"; }

DIR="$(field '.cwd // empty')"
[ -d "$DIR" ] && cd "$DIR"
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
cd "$ROOT" || exit 0

if [ -f package.json ] && jq -e '.scripts.gate' package.json >/dev/null 2>&1; then
  if [ -f pnpm-lock.yaml ]; then GATE="pnpm run gate"
  elif [ -f yarn.lock ]; then GATE="yarn run gate"
  elif [ -f bun.lock ] || [ -f bun.lockb ]; then GATE="bun run gate"
  else GATE="npm run gate"; fi
elif [ -x scripts/gate ]; then GATE="scripts/gate"
else exit 0; fi

# Waiting for a subagent is a pause, not an end.
[ "$(field '[.background_tasks[]? | select(.type == "subagent" or .type == "workflow")] | length')" = 0 ] || exit 0

STATE="$(git rev-parse --git-path nic-core)"; mkdir -p "$STATE"
TRIES="$STATE/tries"; GREEN="$STATE/green"

if field '.last_assistant_message // ""' | grep -qE '^[*[:space:]]*NEEDS YOU:'; then rm -f "$TRIES"; exit 0; fi

# Nothing to test: a clean tree on a commit that a shared branch already has.
BASE=""
for b in origin/HEAD origin/dev origin/main origin/master; do
  git rev-parse -q --verify "$b^{commit}" >/dev/null || continue
  [ -n "$BASE" ] || BASE="$b"
  if [ -z "$(git status --porcelain)" ] && git merge-base --is-ancestor HEAD "$b"; then exit 0; fi
done

code_state() { { git rev-parse HEAD; git diff HEAD; git ls-files -o --exclude-standard -z | xargs -0 shasum; } 2>/dev/null | shasum | cut -d' ' -f1; }
[ "$(cat "$GREEN" 2>/dev/null)" = "$(code_state)" ] && exit 0

# Tests that this work adds as skipped or focused.
SKIP='(^|[^A-Za-z0-9_])((describe|suite|it|test|bench)(\.[a-z]+)*\.(skip|only|todo|skipIf|runIf|fixme)|xit|xtest|xdescribe|fit|fdescribe)([^A-Za-z0-9_]|$)|@pytest\.mark\.(skip|xfail)|@unittest\.skip'
TESTFILE='(\.(test|spec)\.[cm]?[jt]sx?|(^|/)test_[^/]*\.py|_test\.py)$'
FROM="$( [ -n "$BASE" ] && git merge-base HEAD "$BASE" 2>/dev/null || git rev-parse HEAD)"
SKIPPED="$( {
  git diff --name-only --diff-filter=d "$FROM" | grep -E "$TESTFILE" | while IFS= read -r f; do
    git diff -U0 "$FROM" -- "$f" | grep -E '^\+[^+]' | grep -qE "$SKIP" && echo "$f"
  done
  git ls-files -o --exclude-standard | grep -E "$TESTFILE" | while IFS= read -r f; do
    grep -qE "$SKIP" "$f" && echo "$f"
  done
} | sort -u)"

if [ -n "$SKIPPED" ]; then
  WHY="These files add skipped or focused tests:
$SKIPPED"
elif OUT="$($GATE 2>&1 </dev/null)"; then
  # Taken after the run, because a gate may write generated files.
  code_state >"$GREEN"; rm -f "$TRIES"; exit 0
else
  WHY="\`$GATE\` fails:
$(printf '%s' "$OUT" | tail -n 60)"
fi

n=$(($(cat "$TRIES" 2>/dev/null || echo 0) + 1))
if [ "$n" -gt "$MAX" ]; then
  rm -f "$TRIES"
  jq -n --arg m "Tests are still red after $MAX attempts, so Claude stopped. $(printf '%s' "$WHY" | tail -n 15)" '{systemMessage:$m}'
  exit 0
fi
echo "$n" >"$TRIES"
{
  echo "Not done yet (attempt $n of $MAX). $WHY"
  echo
  echo "Fix the cause. Do not skip, weaken or delete a test. If you need a decision, end your message with a line that starts with NEEDS YOU: and says what is red and what you need."
} >&2
exit 2
