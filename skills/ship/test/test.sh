#!/usr/bin/env bash
# Offline tests for ship.sh: fake gh + fake rollback, a local bare repo, no network.
#   bash skills/ship/test/test.sh
set -u
T="$(cd "$(dirname "$0")" && pwd)"; SHIP="$T/../ship.sh"; pass=0 fail=0
run() { # <name> <scenario> <expected exit> [ship args...]
  local name="$1" sc="$2" want="$3"; shift 3
  local D; D="$(mktemp -d)"
  git init -q --bare -b main "$D/origin.git"
  local w="$D/seed"; git clone -q "$D/origin.git" "$w" 2>/dev/null
  git -C "$w" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
  git -C "$w" push -q origin HEAD:main
  git -C "$w" checkout -q -b feature; echo x > "$w/f.txt"; git -C "$w" add f.txt
  git -C "$w" -c user.name=t -c user.email=t@t commit -q -m feature; git -C "$w" push -q origin feature
  printf '{"number":1,"title":"t","state":"OPEN","isDraft":false,"baseRefName":"main","headRefOid":"%s","mergeable":"MERGEABLE","mergeCommit":null,"statusCheckRollup":[],"mergedAt":null}' \
    "$(git -C "$w" rev-parse HEAD)" > "$D/pr.json"
  echo ok > "$D/health"; echo no > "$D/live"
  mkdir -p "$D/bin"; ln -s "$T/fake-gh.py" "$D/bin/gh"
  mkdir -p "$D/cache/test"; git clone -q "$D/origin.git" "$D/cache/test/app"
  out="$(PATH="$D/bin:$PATH" FAKE_DIR="$D" FAKE_SCENARIO="$sc" SHIP_CACHE="$D/cache" SHIP_POLL=1 \
        SHIP_PROFILE_DIRS="$T/profiles" SHIP_ROLLBACK="$T/fake-rollback.sh" bash "$SHIP" "$@" test/app#1 2>&1)"
  got=$?
  rolled=no; [ -f "$D/rolled" ] && rolled=yes
  if [ "$got" = "$want" ]; then pass=$((pass+1)); echo "ok   $name (exit $got, rolled back: $rolled)"
  else fail=$((fail+1)); echo "FAIL $name: exit $got, want $want"; echo "$out" | sed 's/^/     /'; fi
  rm -rf "$D"
}
run "healthy deploy"          ok         0
run "PR check passes"         ok         0 --probe test/app#1=good
run "site down -> rollback"   down       2
run "build fails -> rollback" build_fail 2
run "never live -> rollback"  not_live   2
run "PR check fails -> ask"   ok         3 --probe test/app#1=bad
run "dry run merges nothing"  ok         0 --dry-run
echo "$pass passed, $fail failed"; [ $fail = 0 ]
