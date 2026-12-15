SHIP_BRANCH=main
SHIP_WORKFLOW="CI"
SHIP_BUILD_JOB="build"
SHIP_DEPLOY_JOB="deploy"
SHIP_LIVE_TIMEOUT=6
SHIP_STABLE_SECS=2
ship_health() { [ "$(cat "$FAKE_DIR/health")" = ok ]; }
ship_state() { cat "$FAKE_DIR/live"; }
ship_is_live() { [ "$(cat "$FAKE_DIR/live")" = yes ]; }
ship_probe() { [ "$1" = good ]; }
