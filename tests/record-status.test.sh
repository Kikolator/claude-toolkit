#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
RECORD="$ROOT/plugins/nic-core/scripts/record-status.sh"
g() { git -C "$TMP/work" -c user.name=t -c user.email=t@t "$@"; }
git init -q --bare "$TMP/origin.git"
git init -q -b feat/x "$TMP/work"; g remote add origin "$TMP/origin.git"
g commit -q --allow-empty -m one
record() { : >"$FAKE_GH_LOG"; (cd "$TMP/work" && "$RECORD" "$@") >/dev/null 2>&1 && grep -o 'context=[^ ]*' "$FAKE_GH_LOG" || echo refused; }

check "not pushed"               refused "$(record tests success x)"
g push -q origin feat/x
check "pushed without -u"        context=nic/tests "$(record tests success x)"
check "review"                   context=nic/review "$(record review success x)"
check "partial"                  context=nic/partial "$(record partial success x)"
check "unknown kind"             refused "$(record other success x)"
g commit -q --allow-empty -m two
check "newer commit not pushed"  refused "$(record tests success x)"
g push -q -u origin feat/x
check "pushed with -u"           context=nic/tests "$(record tests success x)"
touch "$TMP/work/new"
check "uncommitted work"         refused "$(record tests success x)"
finish
