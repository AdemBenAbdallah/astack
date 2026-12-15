# ship profiles

A profile tells `ship.sh` how one repository deploys. It is a bash file named
`<owner>__<repo>.sh`, placed in a `ship-profiles/` folder inside any installed skill:

```
~/.claude/skills/<skill>/ship-profiles/acme__api.sh
```

Keep profiles for private or company projects in a private skill repo, not in astack.
`SHIP_PROFILE_DIRS="dir1 dir2"` adds more folders to search, for tests.

## Variables

| Variable | Meaning | Default |
|---|---|---|
| `SHIP_BRANCH` | Branch that deploys to production. PRs into other branches are refused. | the PR's base |
| `SHIP_ORDER` | Lower ships first (API 10, dashboard 20, website 30). | 50 |
| `SHIP_WORKFLOW` | Name of the CI workflow that builds and deploys. | any run on the commit |
| `SHIP_BUILD_JOB` | Job that must succeed. If it fails, the PR is rolled back. | — |
| `SHIP_DEPLOY_JOB` | Job whose start time is "deploy triggered". Skipped or failed = nothing deployed. | — |
| `SHIP_REQUIRED_CHECKS` | PR checks that must be green before merging, one per line. | none |
| `SHIP_LIVE_TIMEOUT` | Seconds after the deploy starts before "never went live" triggers a rollback. | 1200 |
| `SHIP_STABLE_SECS` | Seconds the new version must stay healthy before the next PR ships. | 180 |

With no build and deploy job, the script only waits for the CI run to pass.

## Functions (all optional)

Each one runs in a subshell. Return 0 for yes. Print nothing unless it helps the log.

```bash
ship_health()                         # production answers correctly right now
ship_state()                          # one line naming what runs now (start times, bundle hash, build id)
ship_is_live <deploy_epoch> <build_epoch> <state_before_merge>
                                      # the new version serves everywhere
                                      # state_before is empty when the PR was merged before /ship ran
ship_probe <text>                     # a check only this PR's code passes (from --probe)
ship_premerge <worktree> <base_sha>   # runs on the merge result before merging; non-zero blocks the merge
```

If `ship_premerge` fails, the script runs it again on the base branch alone. If it fails
there too, the problem is the machine, not the PR: the merge goes on, with a note.

A missing `ship_health` or `ship_is_live` counts as healthy or live. Write them: without
them, nothing can trigger a rollback.

## Example

```bash
SHIP_BRANCH=main
SHIP_ORDER=10
SHIP_WORKFLOW="Deploy"
SHIP_BUILD_JOB="build"
SHIP_DEPLOY_JOB="deploy"

ship_health()  { [ "$(curl -s -o /dev/null -m 15 -w '%{http_code}' https://api.example.com/health)" = 200 ]; }
ship_state()   { curl -s -m 10 https://api.example.com/version; }
ship_is_live() { [ "$(ship_state)" != "$3" ] && [ -n "$(ship_state)" ]; }
ship_probe()   { [ "$(curl -s -o /dev/null -m 15 -w '%{http_code}' "https://api.example.com$1")" != 404 ]; }
```
