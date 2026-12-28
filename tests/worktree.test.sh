#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
WT="$ROOT/plugins/nic-core/scripts/worktree.sh"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
TMP="$(cd "$TMP" && pwd -P)"
R="$TMP/repo"; W="$R/.claude/worktrees"
git init -q --bare -b main "$TMP/origin.git"
git clone -q "$TMP/origin.git" "$R" 2>/dev/null
cd "$R" || exit 1
printf '.env*\nnode_modules\n' >.gitignore; echo '{}' >package-lock.json
mkdir -p apps/web && echo x >apps/web/page
git add -A && git commit -qm one && git branch -M main && git push -q origin main
git switch -qc dev && echo dev >only-dev && git add -A && git commit -qm two && git push -q origin dev
git switch -q main
echo secret >apps/web/.env.local; mkdir -p node_modules/pkg apps/web/node_modules/dep apps/old/node_modules
echo m >node_modules/pkg/i; echo d >apps/web/node_modules/dep/i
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
echo '{"new":1}' >"$TMP/lock"; git switch -q dev 2>/dev/null; git -C "$P" switch -q -c lock --no-track origin/dev
cp "$TMP/lock" "$P/package-lock.json"; git -C "$P" commit -qam lock; git -C "$P" push -q origin lock:dev; git -C "$P" switch -q fix/12-dates
check "other lockfile, no copy"    "ok no" "$(run start fix/15) $([ -e "$W/fix-15/node_modules" ] && echo yes || echo no)"
check "and says to install"        yes "$(grep -q 'npm install' "$TMP/out" && echo yes || echo no)"

merged() { export FAKE_GH_MERGED="$1"; }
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
check "finish"                     ok "$(run finish fix/12-dates)"
check "folder gone"                no "$([ -e "$P" ] && echo yes || echo no)"
check "branch gone"                "" "$(git branch --list fix/12-dates)"
check "others stay"                yes "$([ -d "$W/fix-13" ] && echo yes || echo no)"
git remote set-url origin "$TMP/gone.git"
check "origin unreachable"         refused "$(run start fix/16)"
finish
