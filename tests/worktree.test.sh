#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
WT="$ROOT/plugins/nic-core/scripts/worktree.sh"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
TMP="$(cd "$TMP" && pwd -P)"
R="$TMP/repo"; W="$R/.claude/worktrees"
git init -q --bare -b main "$TMP/origin.git"
git clone -q "$TMP/origin.git" "$R" 2>/dev/null
cd "$R" || exit 1
printf '.env*\nnode_modules\n.temp\nWRAP_UP.md\nstuck\n' >.gitignore; echo '{}' >package-lock.json; mkdir supabase; touch supabase/config
mkdir -p apps/web && echo x >apps/web/page
git add -A && git commit -qm one && git branch -M main && git push -q origin main
git switch -qc dev && echo dev >only-dev && git add -A && git commit -qm two && git push -q origin dev
git switch -q main
echo secret >apps/web/.env.local; mkdir -p supabase/.temp; echo ref >supabase/.temp/project-ref; printf private >.git/info/exclude; touch private
 mkdir -p node_modules/pkg apps/web/node_modules/dep apps/old/node_modules
echo m >node_modules/pkg/i; echo d >apps/web/node_modules/dep/i
merged() { export FAKE_GH_MERGED="$1"; }
run() { "$WT" "$@" >"$TMP/out" 2>&1 && echo ok || echo refused; }

echo busy >apps/web/page # someone else's unfinished work in the main folder
check "start"                      ok "$(run start fix/12-dates)"
P="$W/fix-12-dates"
check "prints the folder last"     "$P" "$(tail -1 "$TMP/out")"
check "right branch"               fix/12-dates "$(git -C "$P" branch --show-current)"
check "starts from dev"            dev "$(cat "$P/only-dev" 2>/dev/null)"
check "does not track dev"         "" "$(git -C "$P" rev-parse --abbrev-ref '@{upstream}' 2>/dev/null)"
check "env file copied"            secret "$(cat "$P/apps/web/.env.local" 2>/dev/null)"
check "dependencies copied"        m-d "$(cat "$P/node_modules/pkg/i" 2>/dev/null)-$(cat "$P/apps/web/node_modules/dep/i" 2>/dev/null)"
check "only for known folders"     no "$([ -e "$P/apps/old" ] && echo yes || echo no)"
check "main folder untouched"      "main busy" "$(git branch --show-current) $(cat apps/web/page)"
check "worktrees are ignored"      " M apps/web/page" "$(git status --porcelain)"
check "starting again resumes"     "ok $P" "$(run start fix/12-dates) $(tail -1 "$TMP/out")"
check "from inside a worktree"     "ok $W/fix-13" "$(cd "$P" && run start fix/13) $(tail -1 "$TMP/out")"
check "chosen base"                "ok no" "$(run start fix/14 main) $([ -e "$W/fix-14/only-dev" ] && echo yes || echo no)"
check "shared branch"              refused "$(run start dev)"
check "no branch name"             refused "$(run start)"
check "install ran"                done "$(cat "$P/node_modules/.installed" 2>/dev/null)"
check "base not on origin"         refused "$(run start fix/x project/none)"
check "project links copied"       ref "$(cat "$P/supabase/.temp/project-ref" 2>/dev/null)"
export FAKE_NPM_FAILS=1
check "setup cut off"              refused "$(run start fix/15)"
unset FAKE_NPM_FAILS
check "next start finishes it"     "ok done" "$(run start fix/15) $(cat "$W/fix-15/node_modules/.installed" 2>/dev/null)"
rm -rf "$W/fix-15"
check "folder deleted by hand"     "ok yes" "$(run start fix/15) $([ -d "$W/fix-15" ] && echo yes || echo no)"
check "unreadable dependency"      "ok no" "$(chmod 000 node_modules/pkg/i; run start fix/17) $(chmod 644 node_modules/pkg/i; [ -e "$W/fix-17/node_modules/node_modules" ] && echo yes || echo no)"

git clone -q "$TMP/origin.git" "$TMP/other"
(cd "$TMP/other" && git switch -qc fix/13 origin/dev && git commit -q --allow-empty -m theirs && git push -q origin fix/13)
check "pulls pushed commits"       "ok theirs" "$(run start fix/13) $(git -C "$W/fix-13" log -1 --format=%s)"
(cd "$TMP/other" && git commit -q --allow-empty -m theirs2 && git push -q origin fix/13)
git -C "$W/fix-13" commit -q --allow-empty -m mine
check "diverged is reported"       "ok 1 mine" "$(run start fix/13) $(grep -c WARNING "$TMP/out") $(git -C "$W/fix-13" log -1 --format=%s)"

(cd "$TMP/other" && git switch -q --detach origin/dev && git switch -qc fix/18 && echo '{"v":2}' >package-lock.json && git commit -qam lock1 && git push -q origin fix/18)
FAKE_NPM_REWRITES=1 run start fix/18 >/dev/null
check "lockfile stays as committed" "" "$(git -C "$W/fix-18" status --porcelain)"
(cd "$TMP/other" && echo '{"v":3}' >package-lock.json && git commit -qam lock2 && git push -q origin fix/18)
check "installs again after a pull" "ok 2" "$(run start fix/18) $(grep -c done "$W/fix-18/node_modules/.installed")"
echo $$ >.git/nic-core-start-fix-18
check "another start is running"   refused "$(run start fix/18)"
echo 999999 >.git/nic-core-start-fix-18
check "that start was cut off"     "ok no" "$(run start fix/18) $([ -e .git/nic-core-start-fix-18 ] && echo yes || echo no)"
echo shared >../shared.env; ln -s ../shared.env .env
check "linked .env"                "ok shared" "$(run start fix/19) $(cat "$W/fix-19/.env" 2>/dev/null)"
rm .env
merged "$(git -C "$TMP/other" rev-parse origin/fix/18)"; git branch -q older origin/fix/18~1
git -C "$TMP/other" push -q origin fix/18:older
(cd "$W/fix-18" && git reset -q --hard HEAD~1)
check "finish: merged a later one" "ok " "$(run finish fix/18) $(git branch --list fix/18)"
git branch -q -D older
check "unmerged: wrong folder"     refused "$(run unmerged nowhere)"

mkdir -p "$W/fix-14/db" "$P/db"; echo a >"$W/fix-14/db/1.sql"; echo b >"$P/db/2.sql"; git -C "$P" add db; git -C "$P" commit -qm sql
check "unmerged: both kinds"       "ok 2" "$(run unmerged db) $(grep -c 'sql (fix' "$TMP/out")"
(cd "$TMP/other" && git switch -q dev && mkdir db && echo b >db/2.sql && git add -A && git commit -qm squashed && git push -q origin dev)
export FAKE_GH_OPEN="7 dev feat/far
8 main dev" FAKE_GH_FILES="db/9.sql
db/2.sql
src/a"
check "unmerged: open PRs"         "ok 1" "$(run unmerged db) $(grep -c 'db/9.sql (#7' "$TMP/out")"
check "unmerged: not release PRs"  0 "$(grep -c '#8' "$TMP/out")"
unset FAKE_GH_OPEN FAKE_GH_FILES
(cd "$TMP/other" && git mv db/2.sql db/3.sql && git commit -qm renamed && git push -q origin dev && git switch -qc old HEAD~1 && git push -q origin old)
run start old >/dev/null
check "unmerged: renamed since"    0 "$(run unmerged db >/dev/null; grep -c '(old' "$TMP/out")"
(cd "$TMP/other" && git switch -q dev && git mv db/3.sql db/2.sql && git commit -qm back && git push -q origin dev)
check "unmerged: after a squash"   "ok db/1.sql" "$(run unmerged db) $(cut -d' ' -f1 "$TMP/out")"

git -C "$W/fix-17" switch -q -c fix/17-m2
check "folder has another branch"  "refused yes" "$(run start fix/17) $(grep -q 'fix/17-m2' "$TMP/out" && echo yes || echo no)"
git -C "$W/fix-17" switch -q fix/17

merged ""
check "finish: no merged PR"       refused "$(run finish fix/12-dates)"
merged 0000000000000000000000000000000000000000
check "finish: other commit"       refused "$(run finish fix/12-dates)"
merged "$(git rev-parse fix/12-dates)"
check "finish: from inside it"     refused "$(cd "$P" && run finish fix/12-dates)"
echo x >"$P/new"
check "finish: uncommitted work"   refused "$(run finish fix/12-dates)"
check "keeps that work"            x "$(cat "$P/new" 2>/dev/null)"
rm "$P/new"
echo note >"$P/WRAP_UP.md"
check "finish: ignored file"       "refused yes" "$(run finish fix/12-dates) $(grep -q WRAP_UP "$TMP/out" && echo yes || echo no)"
rm "$P/WRAP_UP.md"; echo changed >"$P/apps/web/.env.local"
check "finish: changed .env"       refused "$(run finish fix/12-dates)"
echo secret >"$P/apps/web/.env.local"
check "finish"                     ok "$(run finish fix/12-dates)"
check "folder gone"                no "$([ -e "$P" ] && echo yes || echo no)"
check "branch gone"                "" "$(git branch --list fix/12-dates)"
check "others stay"                yes "$([ -d "$W/fix-13" ] && echo yes || echo no)"
git branch fix/20 origin/dev; merged "$(git rev-parse fix/20)"
check "finish: branch only"        "ok " "$(run finish fix/20) $(git branch --list fix/20)"
merged "$(git rev-parse fix/17)"; mkdir "$W/fix-17/node_modules/ro"; touch "$W/fix-17/node_modules/ro/f"; chmod 555 "$W/fix-17/node_modules/ro"
check "finish: folder in use"      "refused  yes" "$(run finish fix/17) $(git branch --list fix/17) $(grep -q 'by hand' "$TMP/out" && echo yes || echo no)"
chmod 755 "$W/fix-17/node_modules/ro"
git remote set-url origin "$TMP/gone.git"
check "origin unreachable"         refused "$(run start fix/16)"
finish
