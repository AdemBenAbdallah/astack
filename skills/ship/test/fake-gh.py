#!/usr/bin/env python3
# Fake `gh` for ship.sh tests. State lives in $FAKE_DIR: a bare repo (origin), pr.json, files
# health/live that the test profile reads. Scenario in $FAKE_SCENARIO: ok | down | build_fail | not_live
import json, os, subprocess, sys, time
D = os.environ["FAKE_DIR"]; SC = os.environ.get("FAKE_SCENARIO", "ok")
a = sys.argv[1:]
def opt(name):
    return a[a.index(name) + 1] if name in a else None
def out(obj):
    s = json.dumps(obj); jq = opt("--jq")
    if jq: s = subprocess.run(["jq", "-r", jq], input=s, capture_output=True, text=True).stdout
    sys.stdout.write(s if s.endswith("\n") else s + "\n")
def git(*args, cwd=None):
    return subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()
def write(name, val): open(os.path.join(D, name), "w").write(val)
pr = json.load(open(os.path.join(D, "pr.json")))
iso = lambda t: time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t))
if a[:2] == ["pr", "view"]:
    out(pr)
elif a[:2] == ["pr", "merge"]:
    if opt("--match-head-commit") != pr["headRefOid"]: sys.exit(1)
    w = os.path.join(D, "merge-wt"); subprocess.run(["rm", "-rf", w])
    git("clone", "-q", os.path.join(D, "origin.git"), w)
    git("-c", "user.name=t", "-c", "user.email=t@t", "merge", "--no-ff", "-q", "-m", "Merge pull request #%d" % pr["number"], "origin/feature", cwd=w)
    git("push", "-q", "origin", "HEAD:main", cwd=w)
    pr.update(state="MERGED", mergeCommit={"oid": git("rev-parse", "HEAD", cwd=w)}, mergedAt=iso(time.time()))
    json.dump(pr, open(os.path.join(D, "pr.json"), "w"))
    write("health", "down" if SC == "down" else "ok")
    write("live", "no" if SC == "not_live" else "yes")
elif a[:2] == ["run", "list"]:
    out([] if "--branch" in a else [{"databaseId": 7, "status": "completed"}])
elif a[:2] == ["run", "view"]:
    t = time.time() - 5
    build = "failure" if SC == "build_fail" and not os.path.exists(os.path.join(D, "rolled")) else "success"
    jobs = [{"name": "build", "conclusion": build, "status": "completed", "startedAt": iso(t)},
            {"name": "deploy", "conclusion": "success" if build == "success" else "skipped", "status": "completed", "startedAt": iso(t)}]
    out({"jobs": jobs})
elif a[:2] == ["repo", "clone"]:
    git("clone", "-q", os.path.join(D, "origin.git"), a[3])
else:
    sys.stderr.write("fake gh: unhandled %s\n" % a); sys.exit(2)
