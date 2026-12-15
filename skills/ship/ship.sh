#!/usr/bin/env bash
# Merge a set of PRs in order, wait until each one is live in production, and roll back
# (with the rollback skill) a PR that takes the site down. Stops the train at the first problem.
#
#   ship.sh [--dry-run] [--probe <owner/repo#N>=<text>]... <PR>...
#
#   <PR>     https://github.com/<owner>/<repo>/pull/<n>  or  <owner>/<repo>#<n>
#   --probe  a check that only this PR's code passes, handed to the repo profile (optional)
#   --dry-run  run every check before merging, merge nothing
#
# Per-repo facts (deploy branch, CI job names, how to tell "live" and "healthy") come from a
# profile: <skills dir>/*/ship-profiles/<owner>__<repo>.sh. See README in this folder.
#
# Exit: 0 all live and healthy | 1 blocked before any merge | 2 a PR was rolled back
#       3 stopped, needs a human (details in the log)
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
ROLLBACK="${SHIP_ROLLBACK:-$HERE/../rollback/rollback.sh}"
CACHE="${SHIP_CACHE:-$HOME/.cache/ship}"
POLL="${SHIP_POLL:-20}"

log() { printf '%s  %s\n' "$(date -u +%H:%M:%S)" "$*"; }
die() { log "BLOCKED: $*"; exit 1; }
now() { date -u +%s; }
iso2epoch() { date -u -d "$1" +%s; }
hm() { date -u -d "@$1" +%H:%M; }

dry=0
PRS=()
declare -A PROBE=()
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1; shift ;;
    --probe) PROBE["${2%%=*}"]="${2#*=}"; shift 2 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) PRS+=("$1"); shift ;;
  esac
done
[ ${#PRS[@]} -gt 0 ] || die "no PRs given"
command -v gh >/dev/null && command -v jq >/dev/null || die "needs gh and jq"
[ -x "$ROLLBACK" ] || die "rollback skill not found at $ROLLBACK"

# ---------- profiles ----------
profile_path() { # <owner/repo>
  local f="${1/\//__}.sh" d
  for d in ${SHIP_PROFILE_DIRS:-} "$HOME"/.claude/skills/*/ship-profiles "$HOME"/.agents/skills/*/ship-profiles; do
    [ -f "$d/$f" ] && { echo "$d/$f"; return 0; }
  done
  return 1
}
pvar() { # <slug> <VAR> [default]
  local p; p="$(profile_path "$1")" || { echo "${3:-}"; return; }
  ( source "$p"; v="${!2:-}"; echo "${v:-${3:-}}" )
}
pfn() { # <slug> <function> [args]  -> runs the profile function, returns 99 if absent
  local p slug="$1" fn="$2"; shift 2
  p="$(profile_path "$slug")" || return 99
  ( source "$p"; declare -F "$fn" >/dev/null || exit 99; "$fn" "$@" )
}
healthy() { pfn "$1" ship_health; local r=$?; [ $r = 0 ] || [ $r = 99 ]; }  # no check = healthy
is_live() { local s="$1"; shift; pfn "$s" ship_is_live "$@"; local r=$?; [ $r = 0 ] || [ $r = 99 ]; }

# ---------- local cache clone (never the user's checkout) ----------
clone_of() { # <slug> -> path
  local dir="$CACHE/$1"
  if [ ! -d "$dir/.git" ]; then
    mkdir -p "$(dirname "$dir")"
    gh repo clone "$1" "$dir" -- --quiet --filter=blob:none >/dev/null 2>&1 || return 1
  fi
  git -C "$dir" fetch --quiet origin >/dev/null 2>&1
  echo "$dir"
}

# ---------- parse PRs ----------
declare -A SLUG NUM TITLE HEAD BASE STATE MSHA RESULT MERGED_AT LIVE_AT
KEYS=()
for raw in "${PRS[@]}"; do
  if [[ "$raw" =~ github\.com/([^/]+/[^/]+)/pull/([0-9]+) ]]; then s="${BASH_REMATCH[1]}" n="${BASH_REMATCH[2]}"
  elif [[ "$raw" =~ ^([^/#]+/[^/#]+)#([0-9]+)$ ]]; then s="${BASH_REMATCH[1]}" n="${BASH_REMATCH[2]}"
  else die "cannot read PR '$raw' (use a URL or owner/repo#N)"; fi
  k="$s#$n"; KEYS+=("$k"); SLUG[$k]="$s"; NUM[$k]="$n"
done

# Order: profile SHIP_ORDER (lower first), then the order given.
ORDERED=()
while read -r _ _ k; do ORDERED+=("$k"); done < <(
  i=0; for k in "${KEYS[@]}"; do echo "$(pvar "${SLUG[$k]}" SHIP_ORDER 50) $i $k"; i=$((i+1)); done | sort -n -k1,1 -k2,2)

# ---------- preflight ----------
log "ship: ${#ORDERED[@]} PR(s), in this order: ${ORDERED[*]}"
WARN=()
for k in "${ORDERED[@]}"; do
  s="${SLUG[$k]}" n="${NUM[$k]}"
  profile_path "$s" >/dev/null || WARN+=("$k: no ship profile for $s, so no live or health check is possible")
  for try in 1 2 3 4 5 6; do
    j="$(gh pr view "$n" --repo "$s" --json number,title,state,isDraft,baseRefName,headRefOid,mergeable,mergeCommit,statusCheckRollup,mergedAt)" || die "$k: cannot read the PR"
    [ "$(jq -r .mergeable <<<"$j")" = UNKNOWN ] && [ "$(jq -r .state <<<"$j")" = OPEN ] && { sleep 5; continue; }
    break
  done
  TITLE[$k]="$(jq -r .title <<<"$j")"; HEAD[$k]="$(jq -r .headRefOid <<<"$j")"
  BASE[$k]="$(jq -r .baseRefName <<<"$j")"; STATE[$k]="$(jq -r .state <<<"$j")"
  want="$(pvar "$s" SHIP_BRANCH "${BASE[$k]}")"
  [ "${BASE[$k]}" = "$want" ] || die "$k targets '${BASE[$k]}', but $s deploys from '$want'. Not a production PR."
  case "${STATE[$k]}" in
    MERGED) MSHA[$k]="$(jq -r .mergeCommit.oid <<<"$j")"; MERGED_AT[$k]="$(jq -r .mergedAt <<<"$j")"
            log "$k is already merged ($(git -C "$(clone_of "$s")" log -1 --format=%h "${MSHA[$k]}" 2>/dev/null || echo "${MSHA[$k]:0:7}")); I will only watch its deploy"; continue ;;
    CLOSED) die "$k is closed without merge" ;;
  esac
  [ "$(jq -r .isDraft <<<"$j")" = false ] || die "$k is a draft"
  [ "$(jq -r .mergeable <<<"$j")" = MERGEABLE ] || die "$k cannot be merged ($(jq -r .mergeable <<<"$j")). Resolve the conflicts first."
  while IFS= read -r check; do
    [ -n "$check" ] || continue
    for wait in $(seq 1 45); do
      c="$(gh pr view "$n" --repo "$s" --json statusCheckRollup --jq "[.statusCheckRollup[] | select((.name // .context) == \"$check\") | (.conclusion // .state)] | first // \"MISSING\"")"
      case "$c" in SUCCESS) break ;; ""|PENDING|QUEUED|IN_PROGRESS|EXPECTED|null) sleep 20 ;; *) die "$k: required check '$check' is $c" ;; esac
    done
    [ "$c" = SUCCESS ] || die "$k: required check '$check' did not pass in 15 minutes ($c)"
  done <<<"$(pvar "$s" SHIP_REQUIRED_CHECKS)"
  # Migrations: a revert takes the code back, never the database.
  dir="$(clone_of "$s")" || die "cannot clone $s"
  git -C "$dir" fetch --quiet origin "pull/$n/head" >/dev/null 2>&1
  mb="$(git -C "$dir" merge-base "origin/${BASE[$k]}" "${HEAD[$k]}")"
  sql="$(git -C "$dir" diff --name-only --diff-filter=AM "$mb" "${HEAD[$k]}" | grep -E '(^|/)migrations/.*\.sql$' || true)"
  if [ -n "$sql" ]; then
    risky="$(for f in $sql; do git -C "$dir" show "${HEAD[$k]}:$f" | grep -inE 'drop (column|table|type)|rename|alter type .* add value|set not null|alter column .* type|add column .* not null' | sed "s|^|$f: |"; done | grep -viE 'default' || true)"
    if [ -n "$risky" ]; then
      WARN+=("$k has migration lines a rollback would NOT undo:"$'\n'"$risky")
    else
      WARN+=("$k adds migrations ($(echo "$sql" | wc -l)); they look additive, so a rollback leaves harmless extra columns or tables")
    fi
  fi
done

for w in "${WARN[@]}"; do log "note: $w"; done

# Production must be healthy before we touch it, or a failure gets blamed on the wrong PR.
declare -A SEEN
for k in "${ORDERED[@]}"; do
  s="${SLUG[$k]}"; [ -n "${SEEN[$s]:-}" ] && continue; SEEN[$s]=1
  healthy "$s" || { sleep 20; healthy "$s" || die "$s production is already unhealthy before any merge. Not merging on top of it."; }
done
log "production is healthy"

# ---------- helpers for the train ----------
premerge() { # <key>  -> 0 ok, 1 the PR breaks it
  local k="$1" s="${SLUG[$1]}" dir wt base rc
  dir="$(clone_of "$s")"; base="$(git -C "$dir" rev-parse "origin/${BASE[$k]}")"
  wt="$(mktemp -d "${TMPDIR:-/tmp}/ship-wt.XXXXXX")"
  git -C "$dir" worktree add --quiet --detach "$wt" "$base" >/dev/null 2>&1 || { log "$k: cannot make a worktree"; return 1; }
  if ! git -C "$wt" -c user.name=ship -c user.email=ship@localhost merge --quiet --no-ff --no-edit "${HEAD[$k]}" >/dev/null 2>&1; then
    git -C "$dir" worktree remove --force "$wt"; log "$k: conflicts with ${BASE[$k]}"; return 1
  fi
  log "$k: pre-merge check on the merge result (${BASE[$k]} $(git -C "$dir" rev-parse --short "$base") + PR)"
  pfn "$s" ship_premerge "$wt" "$base"; rc=$?
  if [ $rc != 0 ] && [ $rc != 99 ]; then
    # Same check on the base alone: if that fails too, the machine is the problem, not the PR.
    git -C "$wt" reset --quiet --hard "$base"
    log "$k: check failed; running it on ${BASE[$k]} alone to see if the PR is the cause"
    if pfn "$s" ship_premerge "$wt" "$base"; then
      git -C "$dir" worktree remove --force "$wt"; log "$k: the check passes without the PR and fails with it"; return 1
    fi
    WARN+=("$k: the pre-merge check also fails without the PR, so it could not be used on this machine")
    log "note: the pre-merge check also fails on ${BASE[$k]} alone (machine problem), continuing"
  fi
  git -C "$dir" worktree remove --force "$wt"
  PREMERGE_BASE="$base"
  return 0
}

wait_quiet_branch() { # <slug> <branch>: wait while another merge on that branch has not deployed yet
  local s="$1" b="$2" wf dj ids busy id
  wf="$(pvar "$s" SHIP_WORKFLOW)"; dj="$(pvar "$s" SHIP_DEPLOY_JOB)"
  for i in $(seq 1 60); do
    busy=0
    ids="$(gh run list --repo "$s" --branch "$b" ${wf:+--workflow "$wf"} --limit 10 --json databaseId,status --jq '.[]|select(.status!="completed")|.databaseId')"
    for id in $ids; do
      if [ -z "$dj" ]; then busy=1; break; fi
      st="$(gh run view "$id" --repo "$s" --json jobs --jq "[.jobs[]|select(.name==\"$dj\")][0].status // \"pending\"")"
      [ "$st" = completed ] || { busy=1; break; }
    done
    [ $busy = 0 ] && return 0
    [ "$i" = 1 ] && log "$s: another merge on $b is still deploying, waiting for it first"
    sleep 30
  done
  log "$s: other runs still busy after 30 min, going on"
}

# follow <key> <sha> <before-state> <use-probe 0|1>  -> sets W (result) and W_MSG
#   LIVE | BUILD_FAILED | NO_DEPLOY | CI_STUCK | DOWN | NOT_LIVE | PROBE_FAILED | NO_PROFILE
follow() {
  local k="$1" sha="$2" before="$3" useprobe="$4" s="${SLUG[$1]}"
  local wf bj dj run jobs bconc dconc dstart bstart t0 fails dl stable last st
  W="" W_MSG=""
  wf="$(pvar "$s" SHIP_WORKFLOW)"; bj="$(pvar "$s" SHIP_BUILD_JOB)"; dj="$(pvar "$s" SHIP_DEPLOY_JOB)"
  run=""
  for i in $(seq 1 30); do
    run="$(gh run list --repo "$s" --commit "$sha" ${wf:+--workflow "$wf"} --limit 1 --json databaseId --jq '.[0].databaseId // empty')"
    [ -n "$run" ] && break; sleep 10
  done
  [ -n "$run" ] || { W=CI_STUCK; W_MSG="no CI run started for ${sha:0:7} in 5 minutes"; return; }
  log "$k: CI run $run started"
  if [ -z "$bj$dj" ]; then
    gh run watch "$run" --repo "$s" --exit-status >/dev/null 2>&1 && W=NO_PROFILE || { W=BUILD_FAILED; W_MSG="CI run $run failed"; }
    return
  fi
  t0="$(now)"
  while :; do
    jobs="$(gh run view "$run" --repo "$s" --json jobs 2>/dev/null)" || { sleep "$POLL"; continue; }
    bconc="$(jq -r --arg n "$bj" '[.jobs[]|select(.name==$n)][0] | (.conclusion // "")' <<<"$jobs")"
    dconc="$(jq -r --arg n "$dj" '[.jobs[]|select(.name==$n)][0] | (.conclusion // "")' <<<"$jobs")"
    case "$bconc" in failure|cancelled|timed_out|startup_failure)
      W=BUILD_FAILED; W_MSG="job '$bj' $bconc in run $run"; return ;; esac
    case "$dconc" in
      success) dstart="$(iso2epoch "$(jq -r --arg n "$dj" '[.jobs[]|select(.name==$n)][0].startedAt' <<<"$jobs")")"
               bstart="$(iso2epoch "$(jq -r --arg n "$bj" '[.jobs[]|select(.name==$n)][0].startedAt' <<<"$jobs")")"; break ;;
      failure|cancelled|skipped|timed_out) W=NO_DEPLOY; W_MSG="job '$dj' $dconc in run $run, so nothing was deployed"; return ;;
    esac
    [ $(( $(now) - t0 )) -gt 1800 ] && { W=CI_STUCK; W_MSG="CI run $run not done after 30 minutes"; return; }
    sleep "$POLL"
  done
  log "$k: image built, deploy triggered at $(hm "$dstart") UTC"
  fails=0; dl=$(( dstart + $(pvar "$s" SHIP_LIVE_TIMEOUT 1200) ))
  while :; do
    if healthy "$s"; then fails=0; else fails=$((fails+1)); log "$k: health check failed ($fails in a row)"; fi
    [ $fails -ge 3 ] && { W=DOWN; W_MSG="production unhealthy 3 checks in a row while deploying"; return; }
    [ $fails = 0 ] && is_live "$s" "$dstart" "$bstart" "$before" && break
    [ "$(now)" -gt "$dl" ] && { W=NOT_LIVE; W_MSG="new version not serving $(( ($(now)-dstart)/60 )) min after the deploy started (new servers probably crash at start)"; return; }
    sleep "$POLL"
  done
  LIVE_AT[$k]="$(now)"
  log "$k: new version is live at $(hm "${LIVE_AT[$k]}") UTC, watching it for $(pvar "$s" SHIP_STABLE_SECS 180)s"
  stable=$(( $(now) + $(pvar "$s" SHIP_STABLE_SECS 180) )); fails=0; last="$(pfn "$s" ship_state 2>/dev/null)"
  while [ "$(now)" -lt "$stable" ] || [ $fails -gt 0 ]; do  # never end on a failed check
    sleep "$POLL"
    if healthy "$s"; then fails=0; else fails=$((fails+1)); log "$k: health check failed ($fails in a row)"; fi
    [ $fails -ge 3 ] && { W=DOWN; W_MSG="production unhealthy 3 checks in a row after the new version went live"; return; }
    st="$(pfn "$s" ship_state 2>/dev/null)"
    [ -n "$st" ] && [ -n "$last" ] && [ "$st" != "$last" ] && { WARN+=("$k: servers changed again after going live ($last -> $st), maybe a restart"); log "$k: note: servers changed again ($st)"; last="$st"; }
  done
  if [ "$useprobe" = 1 ] && [ -n "${PROBE[$k]:-}" ]; then
    pfn "$s" ship_probe "${PROBE[$k]}"; rc=$?
    case $rc in 0) log "$k: PR check passed (${PROBE[$k]})" ;; 99) ;; *) W=PROBE_FAILED; W_MSG="the site is up, but the PR check '${PROBE[$k]}' fails"; return ;; esac
  fi
  W=LIVE
}

summary() {
  echo
  echo "| PR | Title | Merged | Live | Result |"
  echo "|---|---|---|---|---|"
  for k in "${ORDERED[@]}"; do
    m="${MERGED_AT[$k]:-}"; [ -n "$m" ] && m="$(date -u -d "$m" +%H:%M)"
    l="${LIVE_AT[$k]:-}"; [ -n "$l" ] && l="$(hm "$l")"
    echo "| $k | ${TITLE[$k]} | ${m:--} | ${l:--} | ${RESULT[$k]:-not merged} |"
  done
  [ ${#WARN[@]} -gt 0 ] && { echo; echo "Notes:"; for w in "${WARN[@]}"; do echo "- $w"; done; }
}

do_rollback() { # <key> <reason>
  local k="$1" s="${SLUG[$1]}" dir out sha before
  log "ROLLBACK $k: $2"
  dir="$(clone_of "$s")"
  before="$(pfn "$s" ship_state 2>/dev/null)"
  out="$(cd "$dir" && "$ROLLBACK" "${NUM[$k]}" --branch "${BASE[$k]}" 2>&1)"; rc=$?
  echo "$out" | sed 's/^/    /'
  if [ $rc != 0 ]; then RESULT[$k]="FAILED, rollback refused: $(echo "$out" | tail -1)"; summary; exit 3; fi
  if echo "$out" | grep -q '^pr '; then RESULT[$k]="FAILED, revert PR opened (merge it to finish): $(echo "$out" | grep -oE 'https://[^ ]+')"; summary; exit 3; fi
  git -C "$dir" fetch --quiet origin "${BASE[$k]}"
  sha="$(git -C "$dir" rev-parse "origin/${BASE[$k]}")"
  log "$k: revert pushed ($(git -C "$dir" rev-parse --short "$sha")), waiting for it to be live"
  follow "$k" "$sha" "$before" 0
  case "$W" in
    LIVE|NO_PROFILE) RESULT[$k]="ROLLED BACK ($2); previous version live again at $(hm "$(now)")" ;;
    *) RESULT[$k]="ROLLED BACK ($2), but the revert is not healthy either: $W $W_MSG. Call DevOps." ; summary; exit 3 ;;
  esac
}

# ---------- the train ----------
for k in "${ORDERED[@]}"; do
  s="${SLUG[$k]}"
  if [ "${STATE[$k]}" = OPEN ]; then
    premerge "$k" || { RESULT[$k]="BLOCKED by the pre-merge check, not merged"; summary; [ -z "${MERGED_ANY:-}" ] && exit 1 || exit 3; }
    if [ "$dry" = 1 ]; then RESULT[$k]="ready (dry run, not merged)"; continue; fi
    wait_quiet_branch "$s" "${BASE[$k]}"
    dir="$(clone_of "$s")"
    if [ "$(git -C "$dir" rev-parse "origin/${BASE[$k]}")" != "$PREMERGE_BASE" ]; then
      log "$k: ${BASE[$k]} moved since the check, checking again"
      premerge "$k" || { RESULT[$k]="BLOCKED by the pre-merge check, not merged"; summary; exit 3; }
    fi
    before="$(pfn "$s" ship_state 2>/dev/null)"
    gh pr merge "${NUM[$k]}" --repo "$s" --merge --match-head-commit "${HEAD[$k]}" >/dev/null 2>&1 \
      || { RESULT[$k]="merge refused by GitHub (new commits pushed?)"; summary; [ -z "${MERGED_ANY:-}" ] && exit 1 || exit 3; }
    MERGED_ANY=1
    j="$(gh pr view "${NUM[$k]}" --repo "$s" --json mergeCommit,mergedAt)"
    MSHA[$k]="$(jq -r .mergeCommit.oid <<<"$j")"; MERGED_AT[$k]="$(jq -r .mergedAt <<<"$j")"
    log "$k: merged ($(echo "${MSHA[$k]}" | cut -c1-8))"
  else
    [ "$dry" = 1 ] && { RESULT[$k]="already merged (dry run, not watched)"; continue; }
    before=""; MERGED_ANY=1
  fi
  follow "$k" "${MSHA[$k]}" "$before" 1
  case "$W" in
    LIVE)         RESULT[$k]="LIVE" ;;
    NO_PROFILE)   RESULT[$k]="merged, CI passed (no profile: live not checked)" ;;
    BUILD_FAILED) do_rollback "$k" "$W_MSG"; summary; exit 2 ;;
    DOWN)         do_rollback "$k" "$W_MSG"; summary; exit 2 ;;
    NOT_LIVE)     do_rollback "$k" "$W_MSG"; summary; exit 2 ;;
    *)            RESULT[$k]="STOPPED: $W_MSG"; summary; exit 3 ;;
  esac
done

summary
log "done"
exit 0
