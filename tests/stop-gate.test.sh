#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# A fake package manager: `npm run gate` runs ./gate.sh and counts the runs.
mkdir -p "$TMP/bin"
printf '#!/usr/bin/env bash\necho x >>"%s/runs"\nexec bash ./gate.sh\n' "$TMP" >"$TMP/bin/npm"
chmod +x "$TMP/bin/npm"; export PATH="$TMP/bin:$PATH"
runs() { [ -f "$TMP/runs" ] && wc -l <"$TMP/runs" | tr -d ' ' || echo 0; }

repo() { # repo <name>: a clone with a gate, on a feature branch, nothing changed
  git init -q --bare -b dev "$TMP/$1.git"
  git clone -q "$TMP/$1.git" "$TMP/$1" 2>/dev/null
  cd "$TMP/$1" || exit 1
  git checkout -q -B dev
  echo '{"scripts":{"gate":"x"}}' >package.json; echo 'exit 0' >gate.sh; echo a >app.ts
  git add -A; git commit -qm init; git push -q -u origin dev; git remote set-head origin dev
  git checkout -q -b feat/x; rm -f "$TMP/runs"
}
ERR="$TMP/err"; OUT="$TMP/out"
stop() { # stop [message] [background json] -> exit code
  jq -n --arg d "$PWD" --arg m "${1:-done}" --argjson b "${2:-[]}" \
    '{hook_event_name:"Stop",session_id:"s1",cwd:$d,last_assistant_message:$m,background_tasks:$b}' |
    "$HOOKS/stop-gate.sh" >"$OUT" 2>"$ERR"
  echo $?
}

repo clean
check "nothing changed: stops"      0 "$(stop)"; check "nothing changed: gate not run" 0 "$(runs)"

echo b >>app.ts
check "changed and green"           0 "$(stop)"; check "gate ran" 1 "$(runs)"
check "same state again"            0 "$(stop)"; check "gate not rerun" 1 "$(runs)"
echo c >>app.ts
check "changed again"               0 "$(stop)"; check "gate rerun" 2 "$(runs)"

repo writes
echo 'date +%s%N >generated.txt; exit 0' >gate.sh
check "gate that writes files"      0 "$(stop)"; check "not rerun after its own output" 0 "$(stop)"; check "ran once" 1 "$(runs)"

repo red
echo 'echo "1 test failed"; exit 1' >gate.sh
check "red blocks"                  2 "$(stop)"
check "shows the failure"           1 "$(grep -c '1 test failed' "$ERR")"
check "waiting for a subagent"      0 "$(stop done '[{"id":"1","type":"subagent","status":"running"}]')"
check "a dev server is no excuse"   2 "$(stop done '[{"id":"1","type":"shell","status":"running"}]')"
check "asking for help"             0 "$(stop 'NEEDS YOU: the spec contradicts itself')"
repo cap
echo 'exit 1' >gate.sh
check "attempt 1" 2 "$(stop)"; check "attempt 2" 2 "$(stop)"; check "attempt 3" 2 "$(stop)"
check "after three attempts"        0 "$(stop)"
check "tells the user"              1 "$(jq -r .systemMessage "$OUT" | grep -c 'still red')"

repo skips
echo "it.skip('pays', () => {})" >pay.test.ts
check "new untracked skipped test"  2 "$(stop)"
check "names the file"              1 "$(grep -c 'pay.test.ts' "$ERR")"
git add -A; git commit -qm wip
check "committed skipped test"      2 "$(stop)"
echo "it('pays', () => {})" >pay.test.ts
check "skip removed"                0 "$(stop)"
echo "describe.only('x', () => {})" >x.spec.ts
check "focused test"                2 "$(stop)"

repo subdir
mkdir -p src; echo 'exit 1' >gate.sh; cd src || exit 1
check "from a subfolder"            2 "$(stop)"

repo nogate
echo '{"scripts":{}}' >package.json; echo z >>app.ts
check "no gate script"              0 "$(stop)"; check "no gate script: nothing run" 0 "$(runs)"
cd "$TMP" && mkdir plain && cd plain
check "outside git"                 0 "$(stop)"
finish
