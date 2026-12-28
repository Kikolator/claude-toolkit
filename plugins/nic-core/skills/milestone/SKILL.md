---
name: milestone
description: Run one milestone from the project's spec and task list end to end (plan, tests first, build, full suite, docs, commit). Use when the user says "next milestone", "do milestone N", "do phase N", "next task on the list" or "continue the build".
argument-hint: "[milestone, phase or task] [unattended]"
---

# Run a milestone

Request: $ARGUMENTS

This skill names no project. Everything specific (where the spec is, which commands are the gate, how commits look) comes from the project's `CLAUDE.md` and the repo itself. Where this skill and `CLAUDE.md` disagree, `CLAUDE.md` wins.

A milestone is the smallest unit on the task list that ships on its own: a numbered phase, or one open item inside a large phase. One milestone, one branch, one pull request.

## 1. Orient

- Read `CLAUDE.md`. Find the spec and the task list it names. If it names none, look for `docs/SPEC.md`, `docs/TODO.md`, `TODO.md`, `ROADMAP.md`.
- Pick the milestone. If the request names one, use it. If not, read the "current milestone" or status note, then take the first open item in list order that is not waiting on a person or an open question.
- Read that item, its "Done when" line, every spec section it points to, and the decisions file if there is one.
- Stop and ask before building when: the spec and the request disagree, the item is outside the spec's scope, the item has an unanswered question, or it needs a new dependency or account.

## 2. Plan

Write a plan of 15 lines at most: what will be built, the acceptance tests you will write, and what you will not touch. Show it and wait for "go". Skip the wait only when the request says unattended, or the session cannot ask.

## 3. Branch

Never build on the default branch. Start a branch (or worktree) from the latest default branch, named the way the existing branches are named.

## 4. Tests first

Write the acceptance tests from the spec and the "Done when" line before the code. Run them and check that they fail for the right reason, not on an import or a typo.

## 5. Build

- Implement until the fast gate is green, then run the full suite. Loop until both are fully green.
- Take the commands from `CLAUDE.md` or the package scripts (for example a `gate` and a `test:all` script). If there are none, run lint, the type check and the unit tests one by one.
- Change the database only the way the project says to (migrations, generated types). Run database and browser tests against local services only.
- Stay inside the milestone. Note other problems you find in the report, do not fix them here.

## 6. Look at it

For any UI work, open it in a browser tool at 390x844 and at 1440x900, take screenshots and fix what looks off. Check empty, loading and error states, and that animations respect reduced motion. Update visual baselines only when the change is intended, and say so. If no browser tool is available, say that the UI was not looked at.

## 7. Record

- Tick the finished items in the task list and update its status note, with the date.
- Add one short entry to the decisions file for each choice that is not obvious from the code.
- If the build changed commands, env vars or layout, update `CLAUDE.md` to match.
- Add follow-ups for a person as open items in the task list: production or hosted steps (deploys, hosted migrations, secrets), placeholders, questions.

## 8. Commit and hand over

- Run the gate one last time, then commit in the style of `git log`. Small focused commits are fine.
- If the project works through pull requests, push the branch and open one. Never merge it, never push to the default branch.
- Do not deploy, run migrations against a hosted database, or change secrets. Those are follow-ups for a person.

## 9. Report

Five lines at most: what shipped, test counts (unit, database, browser), where it lives (branch or pull request), and what needs the user (decisions, env vars, hosted steps).

## Rules

- Never mark a milestone done with a red or skipped test. If a test cannot pass yet, leave the item open and say why.
- Never weaken or delete a test to get to green. If a test is wrong, say so and fix it against the spec.
- A milestone that cannot be finished is reported as not finished, with what is left.
