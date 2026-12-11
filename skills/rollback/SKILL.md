---
name: rollback
description: Roll back a bad release fast by reverting the merged PR on the release branch and pushing the revert, without finding or fixing the bug. Use when the user says a merged PR or the last release broke something and wants it rolled back, reverted, undone or taken back now ("rollback", "revert the last merge", "undo PR 123", "take it back").
---

# rollback

Get production back to the previous version **fast**. This skill does not look for the
problem, does not fix it, and does not test it. It reverts the bad change and pushes.

## Do this, nothing else

1. In the repo, run the script once. No dry run first, no reading the diff, no build, no
   tests, no install. Running `/rollback` is the user's go-ahead to push.

   ```bash
   ~/.claude/skills/rollback/rollback.sh            # newest commit on the default branch
   ~/.claude/skills/rollback/rollback.sh 123        # the merge of PR #123
   ~/.claude/skills/rollback/rollback.sh <sha>      # that commit
   ```

   Add `--branch <name>` when the release branch is not the remote's default branch
   (for example the user says "roll back staging"). If the skill is installed somewhere
   else, find `rollback.sh` next to this file.

2. Tell the user in 2-3 lines: what was reverted (the `revert :` line), the pushed commit,
   and that the deploy now runs from that push. Then stop.

The script never touches the working tree or the current branch, so uncommitted work is
safe. It computes the revert with `git merge-tree` and pushes the new commit straight to
the remote branch, so it takes about a second.

## When the script stops

- **"already a revert"**: the newest commit is a previous rollback. Ask which PR or commit
  to roll back; don't guess.
- **"conflicts with commits merged after"**: later merges touched the same lines. Ask the
  user: roll those back too (run the script for each, newest first), or stop.
- **"moved while rolling back"**: someone pushed at the same moment. Run it again once.
- **direct push blocked** (protected branch): the script pushes `rollback/<sha>` and opens a
  PR. Give the user the PR link and say it must be merged to finish. Don't force-push and
  don't bypass branch protection.

## After

- To bring the change back later, revert the revert (`rollback.sh <revert sha>`), then add
  the fix on top. Re-merging the old branch alone does nothing, because git sees it as
  already merged.
- If the repo's own rules say a fix to one branch needs a twin on another (for example a
  hotfix branch and a develop branch), mention it in one line. Don't do it unless asked.
