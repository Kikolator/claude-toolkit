#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
QUEUE="$ROOT/plugins/nic-core/skills/issue-release-planner/scripts/queue.sh"
export FAKE_TIMELINES="$TMP"
export QUEUE_NOW=2026-12-28T12:00:00Z
git init -q "$TMP/repo" && cd "$TMP/repo" && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m x
issue() { export FAKE_GH_ISSUE="{\"number\":5,\"title\":\"T\",\"state\":\"${2:-OPEN}\",\"labels\":[$1]}"; }
said() { printf '{"event":"commented","created_at":"2026-12-%sZ","user":{"type":"%s"},"body":"%s"}' "$1" "${3:-User}" "$2"; }
label() { printf '{"event":"%s","created_at":"2026-12-%sZ","label":{"name":"%s"}}' "${3:-labeled}" "$1" "$2"; }
closed() { printf '{"event":"closed","created_at":"2026-12-%sZ"}' "$1"; }
ready() { said "$1" '<!-- nic-queue verdict=agent-ready priority=2 -->\nplan'; }
needs() { said "$1" '<!-- nic-queue verdict=needs-nic priority=1 -->\nplan'; }
line() { local n="$1" IFS=,; shift; printf '[%s]' "$*" >"$TMP/$n.json"; }

# propose
printf 'Do it.\n\n**Recommendation:** build it.\n' >"$TMP/ready.md"
printf '**Question:** A or B?\n\n**Recommendation:** A.\n' >"$TMP/needs.md"
printf 'Nothing here\n' >"$TMP/bad.md"
propose() { : >"$FAKE_GH_LOG"; "$QUEUE" propose "$@" >"$TMP/out" 2>&1 || { echo refused; return; }
  grep -qE '^(issue (edit|comment)|label)' "$FAKE_GH_LOG" && echo written || echo shown; }
issue ''; line 5
check "shows by default"         shown   "$(propose 5 agent-ready 1 "$TMP/ready.md")"
check "shows the text"           1       "$(grep -c 'build it' "$TMP/out")"
check "writes when told"         written "$(propose 5 agent-ready 1 "$TMP/ready.md" --write)"
check "sets one planner label"   1       "$(grep -c 'issue edit 5 --add-label agent-ready --remove-label needs-nic' "$FAKE_GH_LOG")"
check "never sets the approval"  0       "$(grep -c 'add-label.*nic-approved' "$FAKE_GH_LOG")"
check "no recommendation"        refused "$(propose 5 agent-ready 1 "$TMP/bad.md" --write)"
check "needs-nic, no question"   refused "$(propose 5 needs-nic 1 "$TMP/ready.md" --write)"
check "needs-nic"                written "$(propose 5 needs-nic 1 "$TMP/needs.md" --write)"
check "unknown verdict"          refused "$(propose 5 nic-approved 1 "$TMP/ready.md" --write)"
check "unknown priority"         refused "$(propose 5 agent-ready 9 "$TMP/ready.md" --write)"
issue '{"name":"nic-approved"}'
check "already approved"         refused "$(propose 5 agent-ready 1 "$TMP/ready.md" --write)"
issue '' CLOSED
check "closed"                   refused "$(propose 5 agent-ready 1 "$TMP/ready.md" --write)"
issue ''; line 5 "$(ready 26T08:00:00)"
check "still waiting"            refused "$(propose 5 agent-ready 1 "$TMP/ready.md" --write)"
line 5 "$(ready 26T08:00:00)" "$(said 26T09:00:00 'also on mobile')"
check "answered, so revise"      written "$(propose 5 agent-ready 1 "$TMP/ready.md" --write)"

# report: one issue per outcome
line 1 "$(ready 26T08:00:00)" "$(label 26T09:00:00 nic-approved)" "$(said 26T10:00:00 'build started')"
line 2 "$(needs 26T08:00:00)" "$(said 26T09:00:00 'Yes, go ahead!')" "$(label 26T09:01:00 nic-approved)"
line 3 "$(ready 26T08:00:00)" "$(said 26T09:00:00 'ok but use B')" "$(label 26T09:01:00 nic-approved)"
line 4 "$(ready 26T08:00:00)" "$(closed 26T09:00:00)"
line 6 "$(ready 26T08:00:00)" "$(said 26T09:00:00 'Deployed' Bot)"
line 7 "$(ready 26T08:00:00)" "$(said 26T09:00:00 'not like this')" "$(needs 27T08:00:00)" "$(label 27T09:00:00 nic-approved)"
line 8 "$(ready 01T08:00:00)" "$(label 01T09:00:00 nic-approved)"
line 9 "$(ready 26T08:00:00)" "$(label 26T09:00:00 nic-approved)" "$(label 26T09:05:00 nic-approved unlabeled)"
FAKE_GH_ISSUES="$(for n in 1 2 3 4 6 7 8 9; do echo "{\"number\":$n,\"title\":\"T$n\",\"state\":\"OPEN\",\"labels\":[]}"; done | jq -s .)"
export FAKE_GH_ISSUES
R="$("$QUEUE" report 7)"
of() { printf '%s\n' "$R" | grep "^#$1 " | awk '{print $2 "/" $3}' | paste -sd' ' -; }
check "approved as is"           agent-ready/confirmed "$(of 1)"
check "said yes"                 needs-nic/confirmed   "$(of 2)"
check "approved with a change"   agent-ready/changed   "$(of 3)"
check "closed instead"           agent-ready/changed   "$(of 4)"
check "a bot is not an answer"   agent-ready/waiting   "$(of 6)"
check "two rounds"               "agent-ready/changed needs-nic/confirmed" "$(of 7)"
check "before the period"        ""                    "$(of 8)"
check "approval taken back"      agent-ready/changed   "$(of 9)"
check "totals, ready"            1 "$(printf '%s\n' "$R" | grep -c '^agent-ready: 1 of 5 answered were confirmed as is, 1 waiting$')"
check "totals, needs"            1 "$(printf '%s\n' "$R" | grep -c '^needs-nic: 2 of 2 answered were confirmed as is, 0 waiting$')"
check "waiting"                  "#6" "$("$QUEUE" waiting | awk '{print $1}')"

# a close is a yes when the proposal said to close
advice() { said "$1" "<!-- nic-queue verdict=needs-nic priority=3 -->\\n**Question:** Close it?\\n\\n**Recommendation:** $2\\n\\n**Done when:** closed."; }
closing() { line 1 "$(advice 26T08:00:00 "$1")" "${@:2}"; "$QUEUE" report 7 | awk '/^#1 /{print $3}'; }
C="$(closed 26T09:00:00)"
check "close it, closed"         confirmed "$(closing 'Close it. Nothing is left.' "$C")"
check "close, closed"            confirmed "$(closing 'Close. Reopen if needed.' "$C")"
check "close as, closed"         confirmed "$(closing 'close this issue as a duplicate of #3.' "$C")"
check "close only, closed"       confirmed "$(closing 'Close it' "$C")"
check "close, but not the issue" changed   "$(closing 'Close the gap in the check.' "$C")"
check "close later in the text"  changed   "$(closing 'Build it. Close it after.' "$C")"
check "close it, other answer"   changed   "$(closing 'Close it.' "$(said 26T08:30:00 'no, add search')" "$C")"
check "close it, no answer"      waiting   "$(closing 'Close it.')"

# next: lowest priority number first, then the oldest approval
line 1 "$(ready 26T08:00:00)" "$(label 26T09:00:00 nic-approved)"
line 2 "$(needs 26T08:00:00)" "$(label 27T09:00:00 nic-approved)"
line 3 "$(ready 26T08:00:00)" "$(label 26T07:00:00 nic-approved)"
line 4 "$(label 26T06:00:00 nic-approved)"
FAKE_GH_ISSUES='[1,2,3,4]'; FAKE_GH_ISSUES="$(printf '%s' "$FAKE_GH_ISSUES" | jq 'map({number:.,title:"T\(.)",state:"OPEN",labels:[{name:"nic-approved"}]})')"
check "order"                    "#2 #3 #1 #4" "$("$QUEUE" next | awk '{print $1}' | paste -sd' ' -)"

# next leaves out what is already being built
ids() { "$QUEUE" next "$@" | grep '^#' | awk '{print $1}' | paste -sd' ' -; }
git branch fix/1-login; git branch pr-2-merge; git branch fix/33-other
check "a branch has started"     "#2 #3 #4" "$(ids)"
check "and is named"             1 "$("$QUEUE" next | grep -c '^Already started: #1 T1$')"
export FAKE_GH_OPEN='[{"headRefName":"claude/x","body":"Closes #2, see #3"},{"headRefName":"fix/4-paging","body":null}]'
check "an open PR has started"   "#3" "$(ids)"
unset FAKE_GH_OPEN; git branch -D -q fix/1-login
stuck() { said "$1" '<!-- nic-build stuck -->\nwhich one?'; }
line 1 "$(ready 26T08:00:00)" "$(label 26T09:00:00 nic-approved)" "$(label 28T09:00:00 agent-building)"
check "the label has started"    "#2 #3 #4" "$(ids)"
check "one at a time, busy"      "Busy: #1 is being built." "$("$QUEUE" next --one-at-a-time)"
line 1 "$(ready 26T08:00:00)" "$(label 26T09:00:00 nic-approved)" "$(label 28T07:00:00 agent-building)"
check "an old build blocks none" "#2 #3 #4" "$(ids --one-at-a-time)"
line 1 "$(ready 26T08:00:00)" "$(label 26T09:00:00 nic-approved)" "$(label 27T07:00:00 agent-building)" "$(stuck 27T08:00:00)" \
  "$(label 27T08:00:01 agent-building unlabeled)" "$(label 27T08:00:01 nic-approved unlabeled)" "$(said 27T09:00:00 'the second')" "$(label 27T09:01:00 nic-approved)"
git branch fix/1-login
check "answered, so it goes on"  "#2 #3 #1 #4" "$(ids)"
check "stuck is not a change"    "#1 agent-ready confirmed T1" "$("$QUEUE" report 7 | grep '^#1 ')"
check "bad option"               refused "$("$QUEUE" next --all >/dev/null 2>&1 || echo refused)"

# start and stuck
run() { : >"$FAKE_GH_LOG"; "$QUEUE" "$@" >"$TMP/out" 2>&1 && echo ok || echo refused; }
printf 'Which one?\n' >"$TMP/stuck.md"
issue ''; line 5
check "start, not approved"      refused "$(run start 5)"
issue '{"name":"nic-approved"}' CLOSED
check "start, closed"            refused "$(run start 5)"
issue '{"name":"nic-approved"}'; line 5 "$(label 26T09:00:00 nic-approved)"
check "start"                    ok "$(run start 5)"
check "start sets the label"     1 "$(grep -c 'issue edit 5 --add-label agent-building --remove-label needs-nic' "$FAKE_GH_LOG")"
check "stuck, never started"     refused "$(run stuck 5 "$TMP/stuck.md")"
git branch fix/5-x
check "start, has a branch"      refused "$(run start 5)"
git branch -D -q fix/5-x
issue '{"name":"nic-approved"},{"name":"agent-building"}'; line 5 "$(label 26T09:00:00 nic-approved)" "$(label 26T10:00:00 agent-building)"
check "start twice"              refused "$(run start 5)"
check "stuck without a text"     refused "$(run stuck 5 "$TMP/none.md")"
check "stuck"                    ok "$(run stuck 5 "$TMP/stuck.md")"
check "stuck hands it back"      1 "$(grep -c 'issue edit 5 --add-label needs-nic --remove-label agent-building,nic-approved' "$FAKE_GH_LOG")"
issue '{"name":"needs-nic"}'
line 5 "$(ready 26T08:00:00)" "$(label 26T09:00:00 nic-approved)" "$(stuck 26T11:00:00)" "$(label 26T11:00:01 nic-approved unlabeled)"
check "no proposal while stuck"  refused "$(propose 5 agent-ready 1 "$TMP/ready.md" --write)"
FAKE_GH_ISSUES='[{"number":5,"title":"T5"}]'
check "waiting shows stuck"      "#5 stuck T5" "$("$QUEUE" waiting)"

FAKE_GH_ISSUES='[]'
check "nothing approved"         "Nothing is approved." "$("$QUEUE" next)"
check "nothing to report"        1 "$("$QUEUE" report | grep -c 'No proposals')"
finish
