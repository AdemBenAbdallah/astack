#!/usr/bin/env bash
# Fake rollback: records the call, pushes a revert-like commit, makes the site healthy again.
set -e
w="$FAKE_DIR/rb-wt"; rm -rf "$w"; git clone -q "$FAKE_DIR/origin.git" "$w"
git -C "$w" -c user.name=t -c user.email=t@t revert -m 1 --no-edit HEAD >/dev/null
git -C "$w" push -q origin HEAD:main
echo "$*" > "$FAKE_DIR/rolled"; echo ok > "$FAKE_DIR/health"; echo yes > "$FAKE_DIR/live"
echo "revert : $(git -C "$w" log -1 --format=%h HEAD~1)"
echo "pushed : $(git -C "$w" rev-parse --short HEAD) to origin/main"
