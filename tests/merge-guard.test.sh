#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

OK='{"__typename":"CheckRun","name":"Test (unit)","workflowName":"CI","status":"COMPLETED","conclusion":"SUCCESS"}'
RED='{"__typename":"CheckRun","name":"Test","status":"COMPLETED","conclusion":"FAILURE"}'
RUNNING='{"__typename":"CheckRun","name":"Build","status":"IN_PROGRESS","conclusion":""}'
REVIEW='{"__typename":"StatusContext","context":"nic/review","state":"SUCCESS"}'
REVIEW_RED='{"__typename":"StatusContext","context":"nic/review","state":"FAILURE"}'
TESTS='{"__typename":"StatusContext","context":"nic/tests","state":"SUCCESS"}'

pr() { # pr <base> [draft] <checks...>
  local base="$1" draft=false; shift
  [ "${1:-}" = draft ] && { draft=true; shift; }
  local IFS=,
  export FAKE_PR="{\"state\":\"OPEN\",\"isDraft\":$draft,\"baseRefName\":\"$base\",\"headRefOid\":\"abc123\",\"statusCheckRollup\":[$*]}"
}
guard() { # guard <command> [cwd] -> allow | ask | deny
  local out
  out="$(jq -n --arg c "$1" --arg d "${2:-$TMP}" '{tool_name:"Bash",cwd:$d,tool_input:{command:$c}}' | "$HOOKS/merge-guard.sh")"
  [ -n "$out" ] || { echo allow; return; }
  printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // "allow"'
}

# Unrelated commands pass
pr dev
check "other command"            allow "$(guard 'pnpm test')"
check "merge in commit message"  allow "$(guard 'git commit -m "explain gh pr merge 5"')"
check "gh pr view"               allow "$(guard 'gh pr view 5')"

# Into dev: green checks and a review
pr dev "$OK" "$REVIEW"
check "dev, green and reviewed"  allow "$(guard 'gh pr merge 5 --squash')"
check "short flag"               allow "$(guard 'gh pr merge 5 -s -d')"
check "with env and chain"       allow "$(guard 'gh pr checks 5 && GH_PAGER= gh pr merge 5 --squash')"
check "PR url"                   allow "$(guard 'gh pr merge https://github.com/a/b/pull/5 --squash')"
check "not a squash"             deny  "$(guard 'gh pr merge 5 --merge')"
check "no method"                deny  "$(guard 'gh pr merge 5')"
check "admin"                    deny  "$(guard 'gh pr merge 5 --squash --admin')"
check "auto"                     deny  "$(guard 'gh pr merge 5 --squash --auto')"
check "no PR number"             deny  "$(guard 'gh pr merge --squash')"
check "variable PR"              deny  "$(guard 'gh pr merge $N --squash')"
check "two merges"               deny  "$(guard 'gh pr merge 5 --squash && gh pr merge 6 --squash')"
check "cd without repo"          deny  "$(guard 'cd ../other && gh pr merge 5 --squash')"
check "cd with repo"             allow "$(guard 'cd ../other && gh pr merge 5 --squash -R a/b')"
check "inside bash -c"           deny  "$(guard 'bash -c "gh pr merge 5"')"
pr dev "$OK";                    check "dev, no review"     deny "$(guard 'gh pr merge 5 --squash')"
pr dev "$OK" "$REVIEW_RED";      check "dev, review failed" deny "$(guard 'gh pr merge 5 --squash')"
pr dev "$RED" "$REVIEW";         check "dev, red check"     deny "$(guard 'gh pr merge 5 --squash')"
pr dev "$RUNNING" "$REVIEW";     check "dev, check running" deny "$(guard 'gh pr merge 5 --squash')"
pr dev "$REVIEW";                check "dev, no checks"     deny "$(guard 'gh pr merge 5 --squash')"
pr dev "$TESTS" "$REVIEW";       check "dev, local tests recorded" allow "$(guard 'gh pr merge 5 --squash')"
pr dev draft "$OK" "$REVIEW";    check "draft"              deny "$(guard 'gh pr merge 5 --squash')"
unset FAKE_PR;                   check "PR can't be read"   deny "$(guard 'gh pr merge 5 --squash')"

# Child PR into a project branch: green, no review needed
pr project/42-trials "$OK";      check "child, green"       allow "$(guard 'gh pr merge 5 --squash')"
pr project/42-trials "$TESTS";   check "child, local tests" allow "$(guard 'gh pr merge 5 --squash')"
pr project/42-trials;            check "child, no evidence" deny  "$(guard 'gh pr merge 5 --squash')"

# Into the release branch: always the user's call, and never while red
pr main "$OK" "$REVIEW";         check "main asks"          ask  "$(guard 'gh pr merge 5 --merge')"
pr master "$OK" "$REVIEW";       check "master asks"        ask  "$(guard 'gh pr merge 5 --merge')"
pr main "$RED";                  check "main, red"          deny "$(guard 'gh pr merge 5 --merge')"

# Ways around gh pr merge
pr dev "$OK" "$REVIEW"
check "api merge"                deny  "$(guard 'gh api -X PUT repos/a/b/pulls/5/merge')"
check "api merge, flag last"     deny  "$(guard 'gh api repos/a/b/pulls/5/merge -X PUT')"
check "api merge state is read"  allow "$(guard 'gh api repos/a/b/pulls/5/merge')"
check "api branch merge"         deny  "$(guard 'gh api -X POST repos/a/b/merges -f base=main -f head=dev')"
check "graphql merge"            deny  "$(guard "gh api graphql -f query='mutation { mergePullRequest(input: {}) { clientMutationId } }'")"
check "push to main"             ask   "$(guard 'git push origin main')"
check "push HEAD to dev"         ask   "$(guard 'git push origin HEAD:dev')"
check "push a branch"            allow "$(guard 'git push -u origin feat/main-menu')"
check "push a tag"               allow "$(guard 'git push origin v1.2.0')"
git init -q -b dev "$TMP/repo"
check "bare push on dev"         ask   "$(guard 'git push' "$TMP/repo")"
git -C "$TMP/repo" checkout -q -b feat/x
check "bare push on a branch"    allow "$(guard 'git push' "$TMP/repo")"

# Shell forms people really type, with a PR into main
pr main "$OK"
while IFS= read -r c; do check "asks: $c" ask "$(guard "$c")"; done <<'EOF'
gh -R a/b pr merge 5 --squash
if true; then gh pr merge 5 --merge; fi
for i in 1; do gh pr merge 5 --merge; done
{ gh pr merge 5 --merge; }
time gh pr merge 5 --merge
command gh pr merge 5 --merge
timeout 60 gh pr merge 5 --merge
! gh pr merge 5 --merge
env X=y gh pr merge 5 --merge
GH_TOKEN="$(gh auth token)" gh pr merge 5 --merge
/opt/homebrew/bin/gh pr merge 5 --merge
gh pr merge --merge 5
echo "$(gh pr merge 5 --merge)"
(gh pr merge 5 --merge) 2>&1 | tail -3
nice -n 10 git push origin main
env -u X git push origin main
sudo -u nic git push origin main
timeout -k 5 60 git push origin main
git commit -m $'it\'s done' && git push origin main && echo 'x'
echo "$( (pwd); git push origin main)"
x="$(case $a in b) git push origin main;; esac)"
EOF
check "number from xargs"        deny  "$(guard 'echo 5 | xargs -n 1 gh pr merge --merge')"
check "placeholder from xargs"   deny  "$(guard 'echo 5 | xargs -I {} gh pr merge {} --merge')"
check "comment ending in \\"     ask   "$(guard $'# release \\\ngit push origin main')"
check "arithmetic shift"         ask   "$(guard $'if (( 1 << n )); then echo; fi\ngit push origin main')"
check "heredoc piped to bash"    ask   "$(guard $'cat <<EOF | bash\ngit push origin main\nEOF')"
check "continued words"          ask   "$(guard $'gh pr \\\n merge 5 --merge')"
check "heredoc fed to bash"      ask   "$(guard $'bash <<EOF\ngh pr merge 5 --merge\nEOF')"

pr dev "$OK" "$REVIEW"
check "continued lines"          allow "$(guard $'gh pr merge 5 \\\n  --squash \\\n  --match-head-commit abc')"
check "continued admin"          deny  "$(guard $'gh pr merge 5 --squash \\\n  --admin')"
: >"$FAKE_GH_LOG"; guard $'gh pr merge 5 --squash \\\n  -R other/repo' >/dev/null
check "checks the named repo"    1     "$(grep -c 'R other/repo' "$FAKE_GH_LOG")"
: >"$FAKE_GH_LOG"; guard 'GH_REPO=other/repo gh pr merge 5 --squash' >/dev/null
check "GH_REPO"                  1     "$(grep -c 'R other/repo' "$FAKE_GH_LOG")"
check "quoted ampersand"         allow "$(guard 'gh pr merge 5 --subject "a & b" --squash')"
check "help"                     allow "$(guard 'gh pr merge --help')"
check "cd to a real folder"      allow "$(guard "cd $TMP && gh pr merge 5 --squash")"
check "merge, then push to dev"  ask   "$(guard 'gh pr merge 5 --squash && git push origin dev')"

# Text about merging is not merging
pr dev
while IFS= read -r c; do check "text: $c" allow "$(guard "$c")"; done <<'EOF'
git commit -m "docs: a; gh pr merge is guarded"
git commit -m "fix guard (gh pr merge without a number)"
git push origin feat/y # not main
grep -rn 'git push origin main' docs
EOF
check "heredoc body"             allow "$(guard $'gh pr create --title x --body "$(cat <<\'EOF\'\n## Test plan\n- don\'t (yet)\ngh pr merge 5\ngit push origin main\nEOF\n)"')"
check "heredoc commit"           allow "$(guard $'git commit -F - <<EOF\nfix: x\n\ngit push origin main\nEOF')"
check "command after a heredoc"  ask   "$(guard $'cat >x <<EOF\nhi\nEOF\ngit push origin main')"

# What counts as tested
VERCEL='{"__typename":"StatusContext","context":"Vercel","state":"SUCCESS"}'
SKIPPED='{"__typename":"CheckRun","name":"Test","workflowName":"CI","status":"COMPLETED","conclusion":"SKIPPED"}'
OLD='{"__typename":"CheckRun","name":"Test","workflowName":"CI","status":"COMPLETED","conclusion":"CANCELLED","startedAt":"2026-01-01T10:00:00Z"}'
NEW='{"__typename":"CheckRun","name":"Test","workflowName":"CI","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-01-01T10:05:00Z"}'
pr project/42 "$VERCEL";         check "only a preview"      deny  "$(guard 'gh pr merge 5 --squash')"
pr dev "$SKIPPED" "$REVIEW";     check "only a skipped test" deny  "$(guard 'gh pr merge 5 --squash')"
pr dev "$SKIPPED" "$OK" "$REVIEW"; check "one skipped job"   allow "$(guard 'gh pr merge 5 --squash')"
pr dev "$OLD" "$NEW" "$REVIEW";  check "superseded run"      allow "$(guard 'gh pr merge 5 --squash')"
pr dev "$OLD" "$REVIEW";         check "cancelled run"       deny  "$(guard 'gh pr merge 5 --squash')"
pr mobile-dev "$OK";             check "other dev branch"    deny  "$(guard 'gh pr merge 5 --squash')"

named() { printf '{"__typename":"CheckRun","name":"%s","workflowName":"%s","status":"COMPLETED","conclusion":"SUCCESS"}' "$1" "${2:-}"; }
for n in 'GitGuardian Security Checks' 'Vercel Deployment Checks' 'Semantic PR check'; do
  pr dev "$(named "$n")" "$REVIEW"; check "not a test: $n"   deny  "$(guard 'gh pr merge 5 --squash')"
done
for n in Vitest Playwright 'Test (unit)' ci; do
  pr dev "$(named "$n")" "$REVIEW"; check "a test: $n"       allow "$(guard 'gh pr merge 5 --squash')"
done
pr dev "$(named build CI)" "$REVIEW"; check "job in a CI workflow" allow "$(guard 'gh pr merge 5 --squash')"
pr dev "$(named Lint CI)" "$SKIPPED" "$REVIEW"; check "lint ran, test skipped" deny "$(guard 'gh pr merge 5 --squash')"

# Pushes, from a repo on dev and from elsewhere
git -C "$TMP/repo" checkout -q -b dev
while IFS= read -r c; do check "on dev: $c" ask "$(guard "$c" "$TMP/repo")"; done <<'EOF'
git push 2>&1
git push 2>&1 | tail -5
git push; echo done
git push origin HEAD
git push -u origin HEAD
git push origin "$(git branch --show-current)"
git push --force-with-lease
git checkout . && git push
git checkout app.ts; git push
(cd /tmp && ls); git push
x=$(cd /tmp && pwd); git push
EOF
check "new branch, then push"    allow "$(guard 'git switch -c feat/y && git push' "$TMP/repo")"
check "push only tags"           allow "$(guard 'git push --tags' "$TMP/repo")"
check "dry run"                  allow "$(guard 'git push --dry-run origin main' "$TMP/repo")"
git -C "$TMP/repo" checkout -q -b feat/z; mkdir -p "$TMP/repo/sub"
check "cd to the top, push"      allow "$(guard 'cd "$(git rev-parse --show-toplevel)" && git push' "$TMP/repo/sub")"
check "cd there and back, push"  allow "$(guard 'cd sub && ls; cd - >/dev/null; git push' "$TMP/repo")"
git -C "$TMP/repo" checkout -q -b dev
check "same, on dev"             ask   "$(guard 'cd sub && ls; cd - >/dev/null; git push' "$TMP/repo")"
check "cd, then push"            ask   "$(guard 'cd repo && git push')"
check "git -C push"              ask   "$(guard "git -C $TMP/repo push")"
check "checkout main, push"      ask   "$(guard 'git checkout main && git merge dev && git push')"
check "quoted main"              ask   "$(guard 'git push origin "main"')"
check "git -c push"              ask   "$(guard 'git -c k=v push origin main')"
check "push in an if"            ask   "$(guard 'if git push origin main; then echo ok; fi')"
check "push everything"          ask   "$(guard 'git push --all')"
check "delete dev"               ask   "$(guard 'git push origin --delete dev')"
check "unknown branch"           deny  "$(guard 'git push origin "$BRANCH"')"

# A folder kept in a variable. The guard follows it when the value is certain.
git -C "$TMP/repo" checkout -q -b feat/x
while IFS= read -r line; do
  check "folder in a variable: $line" allow "$(guard "$line")"
done <<EOF
S=$TMP; cd \$S/repo; git push
S="$TMP" && cd "\$S/repo" && git push -q 2>&1 | tail -2
S=$TMP; D=\${S}/repo; cd "\$D" && git push
export S=$TMP; cd \$S/repo && git push
S=$TMP; git -C \$S/repo push
S=$TMP; git -C \$S -C repo push
S=$TMP X=1; cd \$S/repo && git push
EOF
while IFS= read -r line; do
  check "folder not certain: $line" deny "$(guard "$line" "$TMP/repo")"
done <<EOF
cd \$S/repo; git push
S=\$(mktemp -d); cd \$S; git push
S=$TMP/repo; S=/tmp; cd \$S; git push
S=$TMP/repo; [ -f x ] && S=/tmp; cd \$S; git push
(S=$TMP/repo); cd \$S; git push
S=$TMP/repo ls; cd \$S; git push
S=$TMP/repo; read S; cd \$S; git push
S=$TMP/repo; for S in a b; do cd \$S; git push; done
S=$TMP/repo; unset S; cd \$S; git push
S=$TMP/repo; S+=x; cd \$S; git push
S=$TMP/repo; . ./env.sh; cd \$S; git push
S=$TMP/repo; eval "\$(cat env)"; cd \$S; git push
[ -f x ] && S=$TMP/repo; cd \$S; git push
[ -n "\$S" ] || S=$TMP/repo; cd \$S; git push
f() { S=$TMP/repo; }; cd \$S; git push
if [ -f x ]; then S=$TMP/repo; fi; cd \$S; git push
S=$TMP/repo | cat; cd \$S; git push
S=$TMP/repo & cd \$S; git push
S=$TMP/repo; bash -c 'cd \$S; git push'
S=$TMP/repo; command export S=/tmp; cd \$S; git push
S=$TMP/repo; S[0]=/tmp; cd \$S; git push
S=$TMP/repo; for i in 1 2; do cd \$S; git push; S=/tmp; done
S=$TMP/repo; : \$((S=1)); cd \$S; git push
EOF
check "variable in a heredoc shell" deny "$(guard "$(printf 'bash <<E\nS=%s\nE\ncd $S; git push' "$TMP/repo")" "$TMP/repo")"
check "without HOME"             ask   "$(unset HOME; guard 'git push origin main')"
git -C "$TMP/repo" checkout -q -b dev
check "variable folder, on dev"  ask   "$(guard "S=$TMP; cd \$S/repo && git push")"
REAL="$TMP/real"; git init -q -b feat/x "$REAL"; mkdir "$REAL/sub"
git -C "$REAL" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x; git -C "$REAL" branch dev
check "checkout dev, subfolder"  ask   "$(guard 'git checkout dev && cd sub && git push' "$REAL")"
check "same, variable folder"    ask   "$(guard "S=$REAL; git -C \$S checkout dev; cd \$S/sub; git push")"
pr dev "$OK" "$REVIEW"
check "variable folder, merge"   allow "$(guard "S=$TMP; cd \$S/repo && gh pr merge 5 --squash")"

# MCP merge tools
out="$(printf '{"tool_name":"mcp__github__merge_pull_request","tool_input":{}}' | "$HOOKS/merge-guard.sh" | jq -r .hookSpecificOutput.permissionDecision)"
check "MCP merge tool" deny "$out"
finish
