# astack

Adem's skill stack.

The agent skills I use every day with Claude Code, Codex and other agents.
Public, so take whatever helps you.

## Install on a new machine

```bash
curl -fsSL https://raw.githubusercontent.com/AdemBenAbdallah/astack/main/install.sh | bash
```

This clones the repo to `~/Work/astack` (change it with `SKILLS_DIR=...`) and symlinks
each skill into `~/.claude/skills`, plus `~/.agents/skills`, `~/.codex/skills`,
`~/.gemini/config/skills` (Antigravity / T3 Code), `~/.config/opencode/skills`,
`~/.cursor/skills`, `~/.grok/skills`, and `~/.pi/agent/skills` when those agents are
installed. It also adds an `astack` command to `~/.local/bin`:

```bash
astack update   # pull every skill repo and relink (run this on other machines after a push)
astack list     # installed skills and which repo each comes from
astack status   # uncommitted changes in the skill repos
```

### Private skills

Some of my skills live in private repos (listed in `PRIVATE_REPOS` in `install.sh`). The installer
clones them next to astack and links them only on machines signed in to GitHub with access
(`gh auth login`). Everywhere else they are skipped and the public skills still install.

Just want one skill? With the [skills CLI](https://github.com/vercel-labs/skills):

```bash
npx skills add AdemBenAbdallah/astack --skill council
```

## Skills

| Skill | What it does |
|---|---|
| [council](skills/council/SKILL.md) | `/council <question>` sends one question to Fable 5.2, Opus 5.5, Sonnet 5.5 and Gemini 4 Neon in parallel, then gives a short verdict, a comparison table, and where they agree and differ. Needs [T3 Code](https://github.com/pingdotgg/t3code) (uses its `delegate_task` child agents). |
| [demo-video](skills/demo-video/SKILL.md) | `/demo-video <feature>` records an MP4 demo of a feature in any running web app, with captions and highlighted clicks. Needs Node, Chrome/Chromium and ffmpeg. |
| [rollback](skills/rollback/SKILL.md) | `/rollback [PR# or sha]` reverts the bad merge on the release branch and pushes it in about a second. No checkout, no build, no bug hunt: it only takes the release back. Opens a PR instead if the branch is protected. |
| [ship](skills/ship/SKILL.md) | `/ship` after a feature is done: merges its PRs in order (API, dashboard, website), waits until each is live and healthy in prod, and rolls back by itself (with `rollback`) a PR that takes the site down. Per-repo deploy facts come from profiles you keep in a private skill repo ([format](skills/ship/PROFILE.md)). |
| [better-ui](skills/better-ui/SKILL.md) | Runs by itself when you say you don't like a UI or ask to make it better. The agent fixes it from its own UX judgment and the project's existing style, shows 2-3 screenshot options when unsure, and stops after 2 check rounds. |
| [bro](skills/bro/SKILL.md) | `/bro` restates the last reply in plain words, no jargon. From pstack. |
| [expert](skills/expert/SKILL.md) | `/expert` rewrites your prompt so the task is done like a top expert would: deeper, not bigger. From pstack (`sharpen`). |
| [breaks](skills/breaks/SKILL.md) | `/breaks` finds what a change could break outside the diff and proves the key safety fact by running real code. From pstack (`blast-radius`). |

## Add a new skill

1. Create `skills/<name>/SKILL.md` (frontmatter with `name` and `description`).
2. Run `./install.sh` to link it.
3. Commit and push. On other machines: `astack update`.

For a private skill, push it to its own private repo and add the repo to `PRIVATE_REPOS`.

## Credits

`bro`, `expert` (was `sharpen`) and `breaks` (was `blast-radius`) come from [pstack](https://github.com/cursor/plugins/tree/bf0c7cd/pstack) by Lauren Tan (poteto), MIT license ([copy](licenses/pstack-LICENSE)). `breaks` is lightly edited to not depend on other pstack skills.
