#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
QUEUE="$ROOT/plugins/nic-core/skills/issue-release-planner/scripts/queue.sh"
export FAKE_TIMELINES="$TMP"
export QUEUE_NOW=2026-12-28T12:00:00Z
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

# next: lowest priority number first, then the oldest approval
line 1 "$(ready 26T08:00:00)" "$(label 26T09:00:00 nic-approved)"
line 2 "$(needs 26T08:00:00)" "$(label 27T09:00:00 nic-approved)"
line 3 "$(ready 26T08:00:00)" "$(label 26T07:00:00 nic-approved)"
line 4 "$(label 26T06:00:00 nic-approved)"
FAKE_GH_ISSUES='[1,2,3,4]'; FAKE_GH_ISSUES="$(printf '%s' "$FAKE_GH_ISSUES" | jq 'map({number:.,title:"T\(.)",state:"OPEN",labels:[{name:"nic-approved"}]})')"
check "order"                    "#2 #3 #1 #4" "$("$QUEUE" next | awk '{print $1}' | paste -sd' ' -)"
FAKE_GH_ISSUES='[]'
check "nothing approved"         "Nothing is approved." "$("$QUEUE" next)"
check "nothing to report"        1 "$("$QUEUE" report | grep -c 'No proposals')"
finish
