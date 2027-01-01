#!/usr/bin/env python3
"""Tells how much of the app its tests have run, and fails below the limit: tools/coverage.py <result.xcresult> [percent]"""
import json, subprocess, sys

result, least = sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else 90.0
report = json.loads(subprocess.check_output(["xcrun", "xccov", "view", "--report", "--json", result]))
# The bindings are made by a program and hold much that only other clients call.
files = [f for target in report["targets"] if target["name"] == "Pwnger.app" for f in target["files"] if f["name"] != "msgr.swift"]
for f in sorted(files, key=lambda f: f["lineCoverage"]):
    print(f"{f['lineCoverage']:7.1%} {f['executableLines']:5} {f['name']}")
done = 100 * sum(f["coveredLines"] for f in files) / sum(f["executableLines"] for f in files)
print(f"{done:6.1f}% of the app, at least {least:g}% are needed")
sys.exit(done < least)
