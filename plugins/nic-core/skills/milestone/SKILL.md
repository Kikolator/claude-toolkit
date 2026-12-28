---
name: milestone
description: Build one milestone tests first, from a GitHub issue or the project's task list, until everything is green (plan, failing tests, build, full suite, visual check, docs, commit). Use when the user says "next milestone", "do milestone N", "do phase N", "next task on the list" or "continue the build". For a whole GitHub issue up to the merge, use issue-to-pr.
argument-hint: "[milestone, phase or task] [unattended]"
---

# Run a milestone

Request: $ARGUMENTS

Everything specific (where the spec is, which commands are the gate, how commits look) comes from the project's `AGENTS.md` or `CLAUDE.md` and the repo itself. Where this skill disagrees with them, they win.

A milestone is the smallest piece of work that ships on its own, with one outcome and a "Done when" line.

**Unattended** means: no plan approval, and no PR of your own unless the caller asks for one. It applies when the request says so or when `issue-to-pr` runs this skill.

## 1. Orient

- Find the milestone, in this order: the one the request names, the first open box under `## Milestones` in the GitHub issue being worked on, the first open item in the project's task list (`docs/TODO.md`, `TODO.md`, `ROADMAP.md`) that isn't waiting on a person.
- Read its "Done when" line, every spec section it points to, and the decisions file if there is one.
- Run the gate before changing anything. If it is already red, stop: that is a `NEEDS YOU:`.
- Stop and ask when the spec and the request disagree, a question about it is unanswered, or it needs a new paid service or account.

## 2. Plan

At most 15 lines: what will be built, the tests you will write, and what you won't touch. Show it and wait for "go". When unattended, post it and carry on.

## 3. Branch

Never build on `main` or `dev`. When `issue-to-pr` has set up a branch, use it. Otherwise start one from the latest development branch, named the way existing branches are named.

## 4. Tests first

1. Write the tests from the "Done when" line, before any implementation. Test what the user should get, not how the code does it.
2. Run them. Each must fail because the behaviour is missing, not because of an import, a typo or a broken fixture. A test that passes already proves nothing: fix it or drop it.
3. Commit them on their own, with the failure reason in the commit message:

   ```
   test(booking): one confirmation email per booking

   Fails as expected: 2 emails sent, expected 1
   ```

## 5. Build

- Write the smallest change that turns the tests green, then run the full suite. Repeat until all of it passes.
- Take the commands from the project's rules or package scripts (for example `gate` and `test:all`). If there are none, run lint, the type check and the unit tests one by one.
- A skipped test counts as a failure. So does an older test that this work breaks.
- Change the database only through migrations and generated types. Run database and browser tests against local or staging services, never production.
- Look up library docs through an MCP server or the web before using an API you aren't sure of. Ask before adding a dependency when attended. When unattended, add one only if the milestone clearly needs it, use the latest stable version, and say so.
- Stay inside the milestone. Note other problems in the report.

## 6. Look at it

For UI work, open it in a real browser: Claude in Chrome when it is available, otherwise another browser tool. Go through the main action at 390x844 first, then 1440x900, take screenshots and look at them. Check:

- nothing is cut off, overlapping or scrolling sideways,
- touch targets are at least 44x44 pixels and inputs don't zoom the page,
- loading, empty and error states exist and make sense,
- it works with the keyboard, contrast is sufficient, and reduced motion is respected.

Turn anything that could break again into a browser test. If no browser tool is available, say that the UI wasn't looked at.

## 7. Record

- Tick the milestone in the issue or task list, only when everything is green. When a suite only runs in CI, leave the box open and say so: `issue-to-pr` ticks it when that run is green.
- Add one short entry to the decisions file for each choice that isn't obvious from the code.
- If commands, env vars or layout changed, update the project's rules file.
- List steps only a person can do: secrets, hosted settings, real-device checks.

## 8. Commit and hand over

Run the full suite one last time and commit in the style of `git log`.

- **Unattended:** return to the caller with the report.
- **Attended:** push the branch and open a PR if the project works that way. Merging is up to `issue-to-pr` or the user.

## 9. Report

Five lines at most: what shipped, test counts (unit, database, browser, skipped), where it lives, and what needs the user.

## Rules

- Never mark a milestone done with a red or skipped test, or while a suite still has to run in CI, and never start the next one.
- Never weaken or delete a test to get to green. If a test is wrong, say so and correct it against the spec.
- After three failed attempts at the same test, stop. End the message with a line starting `NEEDS YOU:` that says what is red, what you tried and what you need.
- A milestone that can't be finished is reported as not finished, with what is left.
