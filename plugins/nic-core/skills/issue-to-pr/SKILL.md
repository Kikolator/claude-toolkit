---
name: issue-to-pr
description: >-
  Take a GitHub issue from "here's the issue" to a reviewed squash merge on the
  development branch: confirm the accounts, split the issue into milestones,
  build each one tests first, get an independent review, fix the findings and
  merge. Use whenever the user points at a GitHub issue and wants it planned,
  fixed, built or shipped: "take issue #42", "fix #17", "work through these
  issues", "split #58 into milestones", "handle this bug end to end", "close out
  #58", or a bare issue URL. For one milestone on its own, use milestone. For
  choosing which issue comes next, use issue-release-planner.
argument-hint: "[issue number or URL] [plan only]"
---

# Issue to PR

Request: $ARGUMENTS

One issue in, one squash merge on the development branch out. The user confirms once at the start, and after that only comes in when something is really off.

Commands, branches and conventions come from the repo's `AGENTS.md` or `CLAUDE.md`. Where they disagree with this skill, they win, except for the rules at the end.

**Words used here.** The *development branch* is `dev` where it exists, otherwise the default branch. The *release branch* is `main`. The *gate* is the project's fast check, the *full suite* adds database and browser tests.

**State lives in GitHub**, not in the conversation: milestones in the issue, progress in its checkboxes, evidence as commit statuses on the PR. Any session or tool can pick the work up from there.

**No issue named?** When the user asks for the next approved issue, or a scheduled run does, take the top one of `"${CLAUDE_PLUGIN_ROOT}/skills/issue-release-planner/scripts/queue.sh" next`. Lines that start with `Already started` are not up for grabs. If nothing is left, say so and stop. `agent-ready` is the planner's opinion, not an approval. Never set `nic-approved` yourself.

**Claim an approved issue** before you do anything else with it: `"${CLAUDE_PLUGIN_ROOT}/skills/issue-release-planner/scripts/queue.sh" start <issue>`. It sets `agent-building`, so no other session takes the same one. If it refuses, someone is already on it: don't build it, unless the user asked you to resume that issue.

**Unattended run.** When a scheduled run starts this skill, nobody is there to answer. The approval is the go-ahead, so don't wait in step 3. Wherever this skill says to ask, stop, or end with `NEEDS YOU:`, first push the branch if it has commits, write the question with its options and your recommendation to a temporary file, and run `"${CLAUDE_PLUGIN_ROOT}/skills/issue-release-planner/scripts/queue.sh" stuck <issue> <file>`. That puts it on the issue and takes the approval off until Nic answers. Build one issue per run.

## 1. Read the issue

```bash
gh issue view <number> --json number,title,body,labels,comments,state
```

Read the comments too: the newest one from the author wins over the body. If the issue already has a `## Milestones` section, this is a resumed run: check what is merged, make sure CI on the open PR into the development branch is green, and continue at the first open milestone.

On an issue with the label `nic-approved`, the last comment that starts with `<!-- nic-queue` is what was approved, together with Nic's replies to it. A later comment that starts with `<!-- nic-build stuck` is where an earlier build stopped, and Nic's reply after it is the answer: go on in the branch that is already there. Build that, and don't ask again what it already answers. If the code turns out to need something it doesn't cover, that is a new question.

Then check what is already fixed, because issues go stale. Fetch, and compare every point of the issue with the code on the latest development branch and with `git log origin/<development branch> -E --grep "#<number>([^0-9]|$)"`. Plan only what is left and name the rest in the plan, with the PR that fixed it. If nothing is left, say so with the evidence and offer to close the issue. Don't build anything.

No issue yet? Write one first, with the problem and what done looks like, and show it as part of step 3.

## 2. Split it into milestones

Look at the code the issue touches, then write the milestones. Each one:

- has a single outcome that fits in one sentence without "and",
- leaves the project working,
- ends in a "Done when" line someone can check,
- names the tests that will prove it.

A small bug is one milestone. Don't invent more.

Choose the PR structure:

- **One PR:** up to three milestones that make sense to review together.
- **Parent and children:** more than three, or work that spans web, mobile and database. The parent PR goes from `project/<issue>-<slug>` to the development branch. Each milestone is a child PR into the project branch. If the work touches migrations, auth or payments and their tests can only run in CI, use one PR, because CI usually doesn't run on child PRs.

**Migrations: one issue at a time per staging database.** Worktrees separate files, not the database. If a milestone needs a migration, look for one of another issue that isn't merged yet. This checks the other worktrees and the open PRs:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/worktree.sh" unmerged <migrations folder from the top of the repo>
```

If it lists any, plan your issue, but push no migration to staging until those have merged. Say in step 3 what it waits for. Run it again right before every migration you push, because another session may have started since. Then merge the development branch into yours, and give your migration a later timestamp if a newer one came in. If the push still reports migrations you don't have, stop: that is a `NEEDS YOU:`.

## 3. Confirm once

Run `"${CLAUDE_PLUGIN_ROOT}/scripts/identity.sh"` and show the user, in one message:

- the GitHub account, repo, Supabase project and Vercel project it found,
- the milestones and the PR structure,
- every question you already have.

Wait for the go-ahead. In an unattended run, don't: go on when the accounts are the ones the repo's rules name and you have no open question, and otherwise hand it back as stuck. Then add the plan to the end of the issue body, keeping everything already there:

```markdown
## Milestones
- [ ] **M1: <outcome>.** Done when: <check>. Tests: <what they prove>.
- [ ] **M2: ...**
```

If the request says "plan only", stop here.

## 4. Build the milestones

Always work in a worktree of your own, never in the main folder: another session may be building there. Name the branch the way the repo names them.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/worktree.sh" start <branch>
```

It starts from the latest development branch, copies the `.env` files and project links, installs the dependencies, and prints the folder last. A second run finds the same worktree again and pulls what was pushed since. Move the session into it with `EnterWorktree` and that `path`: the test hook checks the folder the session is in, not one you only `cd` to. In other tools, start the session in that folder. Dev servers aren't separated either, so give yours a free port.

For a parent PR, push the project branch and open the parent as a draft once it has its first child merged. If CI doesn't run on drafts, mark the PR into the development branch ready right away.

For each milestone in order, follow the `milestone` skill in unattended mode. The next one starts only when this one is green, with nothing skipped. A suite that only runs in CI gets its result from the PR into the development branch (the PR itself, or the parent). Until that is green the milestone isn't done, so don't tick it.

**One PR:** the milestones are commits on the same branch. After the first, push and open a draft PR. Always name the branch in a push (`git push -u origin <branch>`), because the merge guard refuses one it can't place.

**Parent and children:** one child branch per milestone, each in its own worktree, started from the updated project branch after the previous child has merged: `worktree.sh start <child branch> project/<issue>-<slug>`. Push the project branch first. Squash merge each child into the project branch when its checks are green. Never rebase a pushed branch.

A child PR that touches migrations, auth or payments gets its own review (step 5) before it merges.

The merge guard wants at least one real test check, so a green deploy preview isn't enough. CI often doesn't run on child PRs. That is fine, and don't add a CI trigger for project branches: those results would still count if the PR is later pointed at the development branch. Instead:

- Run every suite that works locally on the child, and record it on the PR's latest commit: as `tests` when that was the full suite, as `partial` when some suites only run in CI. Name what didn't run. The guard accepts `partial` into a project branch, never into the development branch.
- After each child merges, bring the project branch up to date with the development branch first, because CI doesn't start on a PR with conflicts. Then wait for CI on the parent PR. It targets the development branch, so it runs on all the work so far. If it is red, fix that first, in its own child PR.
- No CI on the parent either? Run the full suite locally on the project branch and record it on the parent's latest commit.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/record-status.sh" partial success "unit 412, 0 skipped. Database and browser: in CI on the parent"
```

PR body, unless the repo has its own template:

```markdown
Closes #<issue>

## What
## Why
## How
## Test plan
- [ ] A step anyone can run word for word, with the expected result.
## Out of scope
```

A child PR says `Part of #<issue>`, never `Closes`.

## 5. Review the whole PR

When every milestone is done, mark the PR ready and get a review from an agent that didn't write the code:

- In Claude Code, run the `code-review` skill with `high <PR number>`.
- Elsewhere, or if that isn't available, give a fresh agent `references/reviewer-brief.md`, the issue, the diff and the repo's rules. Don't tell it why the code looks the way it does.

Then:

- **Real bug, security hole or unmet "Done when":** fix it, with a test that would have caught it.
- **Worth fixing but outside the issue:** open a follow-up issue.
- **Style or taste:** skip it.

Rerun the full suite and have the fixes reviewed once more. If serious findings remain after two rounds, stop and ask. Post one comment on the PR with what was found, what was fixed and what was left, then record the result on the final commit:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/record-status.sh" review success "2 rounds, 4 fixed, 1 follow-up"
```

The status belongs to one commit. Any later push needs a new one, after reviewing what changed.

## 6. Work the test plan

Run every step for real and tick it in the PR description with the result. A step you couldn't run stays open with `(not run: <reason>)`. Never tick a box you didn't execute. If a step needs the user before the merge, that is a reason to stop, not to merge.

A step that only works after the merge, such as opening the page on staging, doesn't hold up a merge into the development branch. Start it with `After the merge:`, run it once the deploy is done, and put it in the report if it needs the user. First check the same behaviour before the merge in the closest way you can. If you can't check it at all beforehand, stop.

## 7. Merge

Check that the development branch does **not** deploy to or migrate a production database. Look at the deploy workflows and the repo's rules, not at the branch name.

- **It doesn't:** squash merge, pinned to the reviewed commit:

  ```bash
  gh pr merge <number> --squash --match-head-commit <sha>
  ```

- **It does, or you can't tell, or the base is the release branch:** leave the PR ready and ask the user to approve the merge.

The merge guard refuses when a check is red, still running or missing, or when the review isn't recorded. Fix the cause. Never look for another way to merge.

Afterwards confirm that the issue closed (close it with a comment if the development branch isn't the default branch), and the staging deploy succeeded. Then clean up: stop your dev server, leave the worktree (`ExitWorktree` with `keep`), run this for each branch you made, and delete its remote branch if GitHub didn't.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/worktree.sh" finish <branch>
```

It refuses when the work isn't merged or saved. Then find out why, and never force it.

You are now back in the main folder, which may hold someone else's unfinished work. If the test hook reports red there, don't fix it: end with `NEEDS YOU:` and say that it isn't from this issue.

## 8. Report

Run `"${CLAUDE_SKILL_DIR}/scripts/notify.sh" "<repo>#<issue> merged" "<title>"`, then at most eight lines: what now works, the PR link, test counts, what the review found, follow-up issues, and what needs the user.

## When to bring the user in

Stop, leave the branch committed, and end the message with a line starting `NEEDS YOU:` that says what is wrong and what the options are. Do this when:

- the same test is still red after three attempts,
- a test can only pass by skipping, weakening or deleting it,
- tests were red before you started,
- the issue has two reasonable readings that behave differently,
- the work needs a login, a secret, a paid service or a new account,
- a migration would delete or rewrite existing data.

Everything else is yours to decide. Record the choice in the PR and carry on.

## Rules that always hold

- Never merge into the release branch, tag a release or deploy to production without the user.
- Never bypass the hooks, use `--admin`, or force-push a shared branch.
- Schema changes go through migration files, never straight to a hosted database.
- One session handles several issues one at a time, each with its own worktree and PR. To work on issues at the same time, use one session per issue.
