#!/usr/bin/env bash
# Revert a merged change on the release branch and push it, fast.
# No checkout, no install, no build: the revert is computed with `git merge-tree`
# and pushed straight to the remote, so your working tree is never touched.
#
#   rollback.sh                  revert the newest commit on the default branch
#   rollback.sh 123              revert the merge of PR #123 (needs gh)
#   rollback.sh <sha|ref>        revert that commit
#   options: --branch <name>  --remote <name>  --dry-run
set -euo pipefail

remote=origin branch="" target="" dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    --branch) branch="$2"; shift 2 ;;
    --remote) remote="$2"; shift 2 ;;
    --dry-run) dry=1; shift ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) target="$1"; shift ;;
  esac
done

die() { echo "rollback: $*" >&2; exit 1; }
git rev-parse --git-dir >/dev/null 2>&1 || die "not inside a git repository"

if [ -z "$branch" ]; then
  branch="$(git symbolic-ref --quiet --short "refs/remotes/$remote/HEAD" 2>/dev/null || true)"
  branch="${branch#"$remote"/}"
  if [ -z "$branch" ]; then
    branch="$(git ls-remote --symref "$remote" HEAD | awk '/^ref:/{sub("refs/heads/","",$2); print $2}')"
  fi
  [ -n "$branch" ] || die "cannot find the default branch; pass --branch"
fi

git fetch --quiet "$remote" "refs/heads/$branch:refs/remotes/$remote/$branch"
tip="$(git rev-parse "refs/remotes/$remote/$branch")"

pr=""
if [ -z "$target" ]; then
  bad="$tip"
  subject="$(git log -1 --format=%s "$bad")"
  case "$subject" in
    Revert\ *) die "the newest commit on $branch is already a revert ($subject). Name the commit or PR to roll back." ;;
  esac
elif [[ "$target" =~ ^#?[0-9]+$ ]]; then
  pr="${target#\#}"
  command -v gh >/dev/null || die "gh is needed to look up PR #$pr; pass the merge commit sha instead"
  read -r state bad < <(gh pr view "$pr" --json state,mergeCommit --jq '.state + " " + (.mergeCommit.oid // "")')
  [ "$state" = MERGED ] && [ -n "$bad" ] || die "PR #$pr is $state, not merged"
  git cat-file -e "$bad^{commit}" 2>/dev/null || git fetch --quiet "$remote" "$bad"
else
  bad="$(git rev-parse --verify "$target^{commit}" 2>/dev/null)" || die "unknown commit: $target"
fi

git merge-base --is-ancestor "$bad" "$tip" || die "$(git log -1 --format='%h %s' "$bad") is not on $remote/$branch"
git rev-parse --verify --quiet "$bad^1" >/dev/null || die "cannot revert the root commit"

subject="$(git log -1 --format=%s "$bad")"
short="$(git rev-parse --short "$bad")"
parents="$(git log -1 --format=%p "$bad" | wc -w)"
echo "branch : $remote/$branch (tip $(git rev-parse --short "$tip"))"
echo "revert : $short $subject"
[ "$parents" -gt 1 ] && echo "         merge commit, keeping parent 1 (the $branch side)"
echo "undoes : $(git diff --shortstat "$bad^1" "$bad")"

# A revert is a 3-way merge with base=bad, ours=tip, theirs=bad^1.
if ! tree="$(git merge-tree --write-tree --merge-base="$bad" "$tip" "$bad^1")"; then
  echo "$tree" | grep -E '^CONFLICT' >&2 || true
  die "the revert conflicts with commits merged after $short. Revert those first (newest first), or fix by hand."
fi
tree="$(echo "$tree" | head -1)"
[ "$tree" != "$(git rev-parse "$tip^{tree}")" ] || die "nothing to revert: $short changes are already gone from $branch"

msg="Revert \"$subject\""$'\n\n'"This reverts commit $(git rev-parse "$bad")."
[ "$parents" -gt 1 ] && msg+=$'\n'"Mainline: parent 1."
[ -n "$pr" ] && msg+=$'\n'"Rolls back PR #$pr."
new="$(git commit-tree "$tree" -p "$tip" -m "$msg")"

if [ "$dry" = 1 ]; then
  echo "dry run: revert commit $(git rev-parse --short "$new") is ready, nothing pushed"
  exit 0
fi

errf="$(mktemp)"
if git push --quiet "$remote" "$new:refs/heads/$branch" 2>"$errf"; then
  rm -f "$errf"
  git fetch --quiet "$remote" "refs/heads/$branch:refs/remotes/$remote/$branch" || true
  echo "pushed : $(git rev-parse --short "$new") to $remote/$branch"
  echo "redo   : to bring the change back later, revert this revert (rollback.sh $(git rev-parse --short "$new"))"
  exit 0
fi

err="$(cat "$errf")"; rm -f "$errf"
if echo "$err" | grep -qiE 'fetch first|non-fast-forward|stale info'; then
  die "$branch moved while rolling back. Run it again."
fi
echo "$err" >&2
command -v gh >/dev/null || die "direct push refused and gh is missing; push $new to a branch and open a PR"
rb="rollback/$short"
git push --quiet "$remote" "$new:refs/heads/$rb"
url="$(gh pr create --base "$branch" --head "$rb" --title "Revert \"$subject\"" --body "$msg")"
echo "pr     : direct push to $branch is blocked, opened $url"
echo "         merge it to finish the rollback"
