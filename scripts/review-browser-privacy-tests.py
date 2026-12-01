#!/usr/bin/env python3
"""Refuse empty, incomplete, repeated, failed or raced browser-privacy CI logs."""
import collections
import hashlib
import json
import os
import pathlib
import re
import sys

def review(path, selection):
    expected = {part.removeprefix(r"OSwindCoreTests\.") for part in selection.split("|")}
    if not expected or not all(re.fullmatch(r"[A-Za-z0-9_]+Tests", name) for name in expected):
        raise ValueError("Explicit browser privacy class selection required")
    data = pathlib.Path(path).read_bytes()
    text = data.decode("utf-8", errors="replace")
    methods = re.findall(r"Test Case '-\[OSwindCoreTests\.(\w+) (test\w+)\]' (passed|skipped|failed) \(", text)
    identities = [(name, method) for name, method, _ in methods]
    classes = {name for name, _, _ in methods}
    counts = collections.Counter(state for _, _, state in methods)
    if len(methods) < 192 or len(identities) != len(set(identities)) or classes != expected:
        raise ValueError("Browser privacy log is incomplete, duplicated or has a different class selection")
    summaries = re.findall(r"Executed (\d+) tests, with (?:(\d+) tests? skipped and )?(\d+) failures", text)
    if "Test Suite 'Selected tests' passed" not in text or not any(int(n)==len(methods) and int(failed)==0 for n,_,failed in summaries):
        raise ValueError("Browser privacy selection has no matching successful terminal suite")
    if counts["passed"] < 191:
        raise ValueError("Too many browser privacy controls were skipped")
    if counts["failed"] or "WARNING: ThreadSanitizer" in text or "Sanitizer:DEADLYSIGNAL" in text:
        raise ValueError("Browser privacy log contains failed methods or sanitizer diagnostics")
    return {"defined":len(methods), "counts":dict(counts), "classes":sorted(classes),
            "logSHA256":hashlib.sha256(data).hexdigest(), "selectionComplete":True,
            "scope":"Software capture admission selection only; no native permission, physical capture or full v0 acceptance."}

if __name__ == "__main__":
    try:
        print(json.dumps(review(sys.argv[1], os.environ.get("OSWIND_BROWSER_PRIVACY_FILTER", "")), indent=2))
    except (ValueError, OSError, IndexError) as error:
        sys.exit(str(error))
