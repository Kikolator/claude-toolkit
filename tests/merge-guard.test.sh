#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

OK='{"__typename":"CheckRun","name":"Lint","status":"COMPLETED","conclusion":"SUCCESS"}'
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
check "api merge check is read"  deny  "$(guard 'gh api repos/a/b/pulls/5/merge -X PUT')"
check "push to main"             ask   "$(guard 'git push origin main')"
check "push HEAD to dev"         ask   "$(guard 'git push origin HEAD:dev')"
check "push a branch"            allow "$(guard 'git push -u origin feat/main-menu')"
check "push a tag"               allow "$(guard 'git push origin v1.2.0')"
git init -q -b dev "$TMP/repo"
check "bare push on dev"         ask   "$(guard 'git push' "$TMP/repo")"
git -C "$TMP/repo" checkout -q -b feat/x
check "bare push on a branch"    allow "$(guard 'git push' "$TMP/repo")"

# MCP merge tools
out="$(printf '{"tool_name":"mcp__github__merge_pull_request","tool_input":{}}' | "$HOOKS/merge-guard.sh" | jq -r .hookSpecificOutput.permissionDecision)"
check "MCP merge tool" deny "$out"
finish
