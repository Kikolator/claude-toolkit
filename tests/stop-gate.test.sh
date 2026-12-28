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

repo quiet
echo 'exit 1' >gate.sh
for i in 1 2 3 4; do stop >/dev/null; done
check "gave up: stays quiet"        0 "$(stop)"; check "gave up: gate not run again" 4 "$(runs)"
echo z >>app.ts
check "new change: blocks again"    2 "$(stop)"

for m in 'NEEDS YOU: x' '**NEEDS YOU:** x' '**NEEDS YOU**: x' '## NEEDS YOU: x' '- NEEDS YOU: x'; do
  repo "ask$((++k))"; echo 'exit 1' >gate.sh
  check "asks: $m"                  0 "$(stop "$m")"; check "then quiet: $m" 0 "$(stop)"
done

repo commit
echo b >>app.ts; stop >/dev/null; git add -A; git commit -qm b
check "committing green work"       0 "$(stop)"; check "gate not rerun after commit" 1 "$(runs)"
check "leaves the index alone"      "" "$(git status --porcelain)"

repo big
{ echo "it.skip('x', () => {})"; for i in $(seq 1 5000); do echo "it('case number $i works', () => {})"; done; } >big.test.ts
check "skip in a big new file"      2 "$(stop)"
git add -A; git commit -qm big
check "skip in a big committed file" 2 "$(stop)"

repo latin
printf 'caf\351\n' >a_latin.txt; echo "it.skip('x', () => {})" >z.test.ts; git add -A
check "skip after a non-UTF-8 file" 2 "$(LC_ALL=en_US.UTF-8 stop)"

repo nested
git init -q sub/inner; echo b >>app.ts; stop >/dev/null
check "nested empty repo: green"    0 "$(stop)"; check "nested empty repo: ran once" 1 "$(runs)"
echo 'exit 1' >gate.sh; for i in 1 2 3 4; do stop >/dev/null; done
check "nested empty repo: quiet"    0 "$(stop)"

repo words
cat >fit.test.ts <<'EOF'
it('makes the images fit the box', () => {
  expect(css).toBe('object-fit: cover')
  draw({ fit: 'cover' }); model.fit(x)
  // never use it.skip(here)
  const box = fit(img, 10); if (fit < 3) return
  /**
   * it.skip('example')
   */
})
EOF
check "the word fit"                0 "$(stop)"

n=0
while IFS='|' read -r file line; do
  repo "form$((++n))"; mkdir -p "$(dirname "$file")"; printf '%s\n' "$line" >"$file"
  check "skip form: $file $line"    2 "$(stop)"
done <<'EOF'
a.test.ts|  fit('x', () => {})
a.test.ts|  xit('x', () => {})
a.test.ts|test.describe.only('x', () => {})
a.test.ts|it.each([1]).skip('x', () => {})
a.test.ts|it.skip.each([1])('x', () => {})
a.test.ts|if (ci) it.skip('x', () => {})
a.test.ts|describe('a', () => { it.skip('b', () => {}) })
a.test.ts|test('a', async ({ page }) => { test.skip(true) })
a.test.ts|it('x', { skip: true }, () => {})
__tests__/a.ts|it.skip('x', () => {})
login.e2e.ts|test.skip('x', () => {})
tests/a.py|    pytest.skip("later")
test_a.py|@pytest.mark.skip(reason="later")
EOF

repo old
body() { for i in 1 2 3 4 5 6 7 8; do echo "it('case $i', () => { expect($i).toBe($i) })"; done; }
{ body; echo "it.skip('old', () => {})"; } >old.test.ts; git checkout -q dev; git add -A; git commit -qm old; git push -q origin dev
git push -q origin dev~1:refs/heads/main; git remote set-head origin main
git checkout -q -B feat/y dev; echo n >>app.ts
check "skip already on dev"         0 "$(stop)"
git mv old.test.ts new.test.ts
check "renamed file with a skip"    0 "$(stop)"
{ body; echo "  it.skip('old', () => {})"; } >new.test.ts
check "reindented skip"             0 "$(stop)"
echo "it.skip('two', () => {})" >>new.test.ts
check "one more skip"               2 "$(stop)"

repo subdir
mkdir -p src; echo 'exit 1' >gate.sh; cd src || exit 1
check "from a subfolder"            2 "$(stop)"

repo nogate
echo '{"scripts":{}}' >package.json; echo z >>app.ts
check "no gate script"              0 "$(stop)"; check "no gate script: nothing run" 0 "$(runs)"
cd "$TMP" && mkdir plain && cd plain
check "outside git"                 0 "$(stop)"
finish
