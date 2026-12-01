#!/usr/bin/env python3
"""Verify the complete OCR, multipart evidence and source lifecycle selection."""
import collections
import hashlib
import json
import pathlib
import re
import sys

CORE = {"EvidenceTextTests", "MultipartEvidenceTests", "OCRRegionHighlightTests", "VisualImageSnapshotTests",
        "VisualRecordingTests", "VisualRetrievalTests", "VisualSourcePlanTests"}
APP = {"OCRHighlightModelTests", "SourceOpeningTests", "SourceReadLifecycleTests",
       "SourceWriteLifecycleTests", "VideoReplayTests"}
EXPECTED = {("OSwindCoreTests", name) for name in CORE} | {("OSwindAppTests", name) for name in APP}

def review(path):
    data = pathlib.Path(path).read_bytes()
    text = data.decode("utf-8", errors="replace")
    methods = re.findall(r"Test Case '-\[(OSwind(?:Core|App)Tests)\.(\w+) (test\w+)\]' (passed|skipped|failed) \(", text)
    identities = [(module, name, method) for module, name, method, _ in methods]
    classes = {(module, name) for module, name, _, _ in methods}
    counts = collections.Counter(state for _, _, _, state in methods)
    if len(methods) < 99 or len(set(identities)) != len(identities) or classes != EXPECTED:
        raise ValueError("OCR highlight log has missing, duplicate or differently scoped methods")
    summaries = re.findall(r"Executed (\d+) tests, with (?:(\d+) tests? skipped and )?(\d+) failures", text)
    if "Test Suite 'Selected tests' passed" not in text or not any(int(n)==len(methods) and int(failed)==0 for n,_,failed in summaries):
        raise ValueError("OCR highlight log has no matching successful terminal suite")
    if counts["passed"] < 99 or counts["failed"] or counts["skipped"]:
        raise ValueError("Required OCR/source controls did not all pass")
    if "WARNING: ThreadSanitizer" in text or "Sanitizer:DEADLYSIGNAL" in text:
        raise ValueError("OCR highlight log contains sanitizer diagnostics")
    return {"defined":len(methods),"counts":dict(counts),"classes":sorted(".".join(value) for value in classes),
            "logSHA256":hashlib.sha256(data).hexdigest(),"selectionComplete":True,
            "scope":"OCR selection, bounded multipart literal evidence, authored Vision and source/replay software lifecycle; no model accuracy, physical capture or power claim."}

if __name__ == "__main__":
    try:
        print(json.dumps(review(sys.argv[1]),indent=2))
    except (ValueError, OSError, IndexError) as error:
        sys.exit(str(error))
