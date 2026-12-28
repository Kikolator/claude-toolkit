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

STATE="$(git rev-parse --absolute-git-dir)/nic-core"; mkdir -p "$STATE"
TRIES="$STATE/tries"; GREEN="$STATE/green"; GAVE_UP="$STATE/gave-up"

# Names the files as they are now, so committing them changes nothing.
code_state() (
  index="$STATE/index.$$"; trap 'rm -f "$index"' EXIT
  # Read from HEAD, not copied: a copied index misses edits made in the same second.
  export GIT_INDEX_FILE="$index"
  git read-tree HEAD 2>/dev/null
  git add -A >/dev/null 2>&1 && git write-tree 2>/dev/null && exit
  # git add refuses some trees, such as one with an empty repo inside.
  unset GIT_INDEX_FILE
  { git rev-parse HEAD; git diff HEAD; git ls-files -o --exclude-standard -z | xargs -0 shasum; } 2>/dev/null | shasum
)
is_state() { [ -s "$1" ] && [ "$(cat "$1")" = "$(code_state)" ]; }
# Red, but the user knows: stay quiet until the code changes.
give_up() { rm -f "$TRIES"; code_state >"$GAVE_UP"; }

if field '.last_assistant_message // ""' | grep -E '^[[:space:]#>*_-]*NEEDS YOU[*_]*:' >/dev/null; then give_up; exit 0; fi

# Nothing to test: a clean tree on a commit that a shared branch already has.
# Otherwise the base is the shared branch with the fewest commits in between.
BASE=""; NEAREST=""
for b in origin/dev origin/HEAD origin/main origin/master; do
  git rev-parse -q --verify "$b^{commit}" >/dev/null || continue
  if [ -z "$(git status --porcelain)" ] && git merge-base --is-ancestor HEAD "$b"; then exit 0; fi
  ahead="$(git rev-list --count "$b..HEAD")"
  if [ -z "$BASE" ] || [ "$ahead" -lt "$NEAREST" ]; then BASE="$b"; NEAREST="$ahead"; fi
done
is_state "$GREEN" && exit 0
is_state "$GAVE_UP" && exit 0

# Tests that this work adds as skipped or focused. Counted per file as lines
# added minus lines removed, so a moved or reindented skip isn't new. Strings and
# comments are taken out first. New files are fed in as if they were a diff.
TESTFILE='(\.(test|spec|e2e|cy)\.[cm]?[jt]sx?|(^|/)(__tests__|tests?|e2e)/.*\.([cm]?[jt]sx?|py)|(^|/)test_[^/]*\.py|_test\.py)$'
FROM="$( [ -n "$BASE" ] && git merge-base HEAD "$BASE" 2>/dev/null || git rev-parse HEAD)"
SKIPPED="$(
  export LC_ALL=C TESTFILE
  {
    git -c core.quotePath=false diff -M -U0 --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ "$FROM"
    git -c core.quotePath=false ls-files -o --exclude-standard | grep -E "$TESTFILE" | while IFS= read -r f; do
      printf 'diff --git \n+++ b/%s\n@@ \n' "$f"; sed 's/^/+/' "$f"; echo
    done
  } | awk '
    function skips(line) {
      line = " " substr(line, 2)
      gsub(/\\./, "", line)
      gsub(/"[^"]*"|\047[^\047]*\047|`[^`]*`/, "S", line)
      if (line ~ /^[ \t]*(\*|\/\*)/) return 0
      sub(/\/\/.*/, "", line)
      if (file ~ /\.py$/) sub(/#.*/, "", line)
      return line ~ /[^A-Za-z0-9_.$](describe|suite|it|test|bench)(\.[a-z]+|\([^()]*\))*\.(skip|only|todo|skipIf|runIf|fixme)[ \t]*[(.<S]/ ||
        line ~ /[^A-Za-z0-9_.$](xit|xtest|xdescribe|fit|fdescribe)(\.[a-z]+)*[ \t]*\([ \t]*S/ ||
        line ~ /[^A-Za-z0-9_.$](describe|suite|it|test)\([ \t]*S,[ \t]*\{[^}]*(skip|only|todo):[ \t]*(true|S)/ ||
        line ~ /@pytest\.mark\.(skip|xfail)|@unittest\.skip|[^A-Za-z0-9_.]pytest\.skip\(/
    }
    /^diff --git / { file = ""; header = 1; next }
    header && /^\+\+\+ / { file = substr($0, 7); sub(/\t$/, "", file); next }
    /^@@ / { header = 0; next }
    header || file == "" || file !~ ENVIRON["TESTFILE"] { next }
    /^\+/ && skips($0) { n[file]++ }
    /^-/ && skips($0) { n[file]-- }
    END { for (f in n) if (n[f] > 0) print f }' | sort
)"

if [ -n "$SKIPPED" ]; then
  WHY="These files add skipped or focused tests:
$SKIPPED"
elif OUT="$($GATE 2>&1 </dev/null)"; then
  # Taken after the run, because a gate may write generated files.
  code_state >"$GREEN"; rm -f "$TRIES" "$GAVE_UP"; exit 0
else
  WHY="\`$GATE\` fails:
$(printf '%s' "$OUT" | tail -n 60)"
fi

n=$(($(cat "$TRIES" 2>/dev/null || echo 0) + 1))
if [ "$n" -gt "$MAX" ]; then
  give_up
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
