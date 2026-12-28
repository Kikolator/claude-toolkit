#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
run() { printf '%s' "$1" | "$HOOKS/approval-guard.sh" | jq -r '.hookSpecificOutput.permissionDecision' | grep . || echo allow; }
guard() { run "$(jq -n --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}')"; }

check "add the label"            deny  "$(guard 'gh issue edit 5 --add-label nic-approved')"
check "equals sign"              deny  "$(guard 'gh issue edit 5 --add-label=nic-approved')"
check "in a list, other case"    deny  "$(guard 'gh issue edit 5 --add-label "bug,Nic-Approved"')"
check "new issue"                deny  "$(guard 'gh issue create -t x -b y -l nic-approved')"
check "short flag, attached"     deny  "$(guard 'gh issue create -t x -b y -lnic-approved')"
check "repo named first"         deny  "$(guard 'gh -R a/b issue edit 5 --add-label nic-approved')"
check "repo flag, nothing else"  allow "$(guard 'gh -R')"
check "on a pull request"        deny  "$(guard 'gh pr edit 5 --add-label nic-approved')"
check "in a loop"                deny  "$(guard 'for n in 1 2; do gh issue edit $n --add-label nic-approved; done')"
check "inside bash -c"           deny  "$(guard 'bash -c "gh issue edit 5 --add-label nic-approved"')"
check "label in a variable"      deny  "$(guard 'L=nic-approved; gh issue edit 5 --add-label "$L"')"
check "api, field"               deny  "$(guard 'gh api repos/a/b/issues/5/labels -f "labels[]=nic-approved"')"
check "api, input"               deny  "$(guard 'gh api repos/a/b/issues/5/labels --input x.json')"
check "api, whole issue"         deny  "$(guard 'gh api -X PATCH repos/a/b/issues/5 -f "labels[]=nic-approved"')"
check "api, graphql"             deny  "$(guard 'gh api graphql -f query="mutation { addLabelsToLabelable(input: {}) { x } }"')"
check "rename to it"             deny  "$(guard 'gh label edit ready --name nic-approved')"

check "other label"              allow "$(guard 'gh issue edit 5 --add-label agent-ready')"
check "take it away"             allow "$(guard 'gh issue edit 5 --remove-label nic-approved')"
check "read the queue"           allow "$(guard 'gh issue list --label nic-approved')"
check "define the label"         allow "$(guard 'gh label create nic-approved --color 0E8A16')"
check "read labels by api"       allow "$(guard 'gh api repos/a/b/issues/5/labels')"
check "remove by api"            allow "$(guard 'gh api -X DELETE repos/a/b/issues/5/labels/nic-approved')"
check "mention in a comment"     allow "$(guard 'gh issue comment 5 --body "add nic-approved to approve"')"
check "mention in a commit"      allow "$(guard 'git commit -m "gh issue edit 5 --add-label nic-approved"')"
check "other command"            allow "$(guard 'pnpm test')"

check "github tool, label"       deny  "$(run '{"tool_name":"mcp__github__issue_write","tool_input":{"labels":["bug","nic-approved"]}}')"
check "github tool, no label"    allow "$(run '{"tool_name":"mcp__github__issue_write","tool_input":{"labels":["bug"],"body":"nic-approved"}}')"
finish
