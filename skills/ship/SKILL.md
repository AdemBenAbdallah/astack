---
name: ship
description: Merge the finished PRs of a feature into production in the right order (API, then dashboard, then website), wait until each one is live and healthy, and roll back by itself a PR that takes the site down. Use when the user types /ship, or asks to merge the PRs and tell them when it is in prod ("merge them", "merge the dash when the API is live", "ship it", "take it to prod").
argument-hint: "[PR URLs or numbers]  (empty = the PRs of this feature)"
---

# ship

One command after a feature is done: every PR of the feature goes to production in order, and
the user hears back once, when it is all live, or when something was rolled back.

Typing `/ship` (or asking to merge and deploy) is the user's go-ahead to merge **and** to roll
back by itself. Don't ask for confirmation again. Only ask when you can't tell which PRs to ship.

The script does the risky parts: [ship.sh](ship.sh). Your job is to find the PRs, pick a check
for each, start the script, and report.

## 1. Find the PRs

`$ARGUMENTS` lists PRs (URLs, `owner/repo#N`, or bare numbers for the current repo)? Use those.
Otherwise collect the PRs of the feature you just worked on:

- PRs this thread created or is linked to (T3 Code: `list_thread_pull_requests`), and the PRs
  named in this conversation as "the PRs" of the feature.
- The current branch's PR (`gh pr view --json url,body`), plus every PR URL in its body
  (pair links such as "Pair: …", "Dashboard: …").
- Same branch name in sibling repos: `gh pr list --repo <owner>/<sibling> --head <branch> --state all`.

Keep PRs that are open or already merged (the user often merges the first one: "I merged the
API, do the rest"; pass those too, the script then only watches their deploy). Drop PRs into a
non-production branch, such as a develop twin, and say so in one line. If you find nothing,
or two different sets, ask once.

## 2. Read each PR before shipping

- **Manual steps.** Read the PR body (a "Deploy" section is common). If something must happen
  **before** the merge (a setting, a secret, a template approval, a data script), stop and
  tell the user. Steps that come after the merge go in the final report.
- **A check for each PR (probe).** Pick something that only this PR's code passes, so "live"
  means this PR's code is live and not only that the servers restarted. Write it in the form
  the repo's profile expects (see the profile's `ship_probe` comment, or its folder's
  SKILL.md). Typical choices: a new route path (old code answers 404), a new translation key,
  or `path|text` for a web page. Skip the probe when nothing obvious exists.

If the profile folder has a SKILL.md with project notes (`~/.claude/skills/*/ship-profiles/../SKILL.md`), read it now.

## 3. Run the script in the background

```bash
~/.claude/skills/ship/ship.sh <PR> <PR> ... [--probe <owner/repo#N>=<text>]...
```

It runs for 15 to 45 minutes, so start it with `run_in_background` (in T3 Code, then call
`t3_background_wait` with its task id). Tell the user in one line the order you are shipping in,
then end your turn. Don't poll it. You are told when it exits.

What the script does, so you can explain it:

1. Checks every PR: it targets the production branch, isn't a draft, has no conflicts, and
   its required checks are green. It flags migrations that a revert would not undo. Production
   must be healthy before anything is merged.
2. For each PR, in profile order: it runs the profile's pre-merge check on the exact merge
   result (base branch + PR), waits for any other deploy on that branch, merges with
   `--match-head-commit`, watches CI until the deploy job runs, then waits until the new
   version serves everywhere, stays healthy for a few minutes, and passes the probe.
3. It rolls back with the `rollback` skill, by PR number (never "the newest commit", because
   someone else may have merged) when:
   - production fails 3 health checks in a row;
   - the image build fails;
   - the new version isn't serving 20 minutes after the deploy started.
   It then watches the revert until production is healthy again, and stops the train.
4. A failing probe while the site is up does **not** roll back: it stops and asks.

## 4. Report when it exits

Lead with the answer, then paste the script's table.

| Exit | Say |
|---|---|
| 0 | Everything is live in production, with the live times. Add the manual after-merge steps from step 2. |
| 1 | Nothing was merged, and the reason (`BLOCKED:` line). What to fix. |
| 2 | Which PR was rolled back and why, and that production runs the previous version again. Say which PRs stayed live (earlier ones are kept on purpose). If the PR had migrations, say plainly that the database changes stay. To bring it back: fix on the branch, then revert the revert (see the rollback skill). |
| 3 | What stopped and what the user must decide or do. Nothing more was merged. |

Then do the project's own after-merge rules (for example: removing merged worktrees, a reminder
about develop twins, the message for the client).

## Rules

- Never merge around the script (no `gh pr merge` by hand, no `--admin`, no force push).
- Never stop or kill processes you did not start. Other sessions run servers on this machine.
- Don't add CI jobs to make shipping safer. The checks run here.
- A repo with no profile still merges, but nothing can confirm it is live or healthy. Say so
  before you start.

## Profiles

Each repo's facts (production branch, CI job names, how to tell "live" and "healthy", the
pre-merge check) live in a profile, outside this public skill:
`~/.claude/skills/<any skill>/ship-profiles/<owner>__<repo>.sh`. Keep private profiles in a
private skill repo. The format is in [PROFILE.md](PROFILE.md). Offline tests: `bash test/test.sh`.
