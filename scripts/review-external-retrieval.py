#!/usr/bin/env python3
"""Independently read raw CLI replies and recompute a supported complete retrieval result.

Does not import the runner or trust its ranking/aggregate arrays. The original
SQLite title/text rows are read separately from the CLI's export path.
"""
import csv
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import sqlite3
import sys


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load(path):
    return json.loads(path.read_text())


def review(prepared, output):
    plan = load(prepared / "protocol.json")
    report = load(output / "result.json")
    assert sha(prepared / "protocol.json") == report["protocolSHA256"]
    for name, checksum in plan["inputs"].items():
        assert sha(prepared / name) == checksum
    app = Path(plan["app"])
    assert {str(p.relative_to(app)): sha(p) for p in app.rglob("*") if p.is_file()} == plan["appFiles"]
    docs = {v["_id"]: v for v in map(json.loads, (prepared / "corpus.jsonl").read_text().splitlines())}
    questions = {v["_id"]: v["text"] for v in map(json.loads, (prepared / "queries.jsonl").read_text().splitlines())}
    gold = {}
    with (prepared / "test.tsv").open() as f:
        for row in csv.DictReader(f, delimiter="\t"):
            assert row["score"] == "1"
            q, d = row["query-id"], row["corpus-id"]
            assert q in questions and d in docs and d not in gold.get(q, set())
            gold.setdefault(q, set()).add(d)
    # Independent fixed dataset contract; never derive expected size from results.
    expected = {"scifact-test": (5183, 300, "scifact-"),
                "cqadupstack-webmasters-test": (17405, 506, "cqa-webmasters-")}
    document_count, query_count, prefix = expected[plan.get("datasetKey", "scifact-test")]
    assert len(docs) == document_count and len(gold) == query_count
    if plan.get("datasetKey", "scifact-test") == "scifact-test":
        assert sum(map(len, gold.values())) == 339
    assert plan.get("nativeIDPrefix", "scifact-") == prefix
    database = output / "library/memory.sqlite"
    connection = sqlite3.connect(f"file:{database.resolve()}?mode=ro", uri=True)
    try:
        rows = connection.execute("SELECT id,title,text,kind,app,timestamp,payload FROM memories").fetchall()
    finally:
        connection.close()
    assert len(rows) == len(docs)
    for identity, title, text, kind, app, timestamp, payload in rows:
        assert identity.startswith(prefix)
        source = docs[identity[len(prefix):]]
        assert title == source["title"] and text == source["text"] and kind == "note" and app == ""
        assert timestamp == datetime(2001,1,1,tzinfo=timezone.utc).timestamp()
        memory = json.loads(payload)
        assert memory["bundleID"] == ""
        assert not any(memory.get(k) for k in ("imagePath","audioPath","videoPath","transcript","visualRecording"))
    invocation_rows = load(output / "invocations.json")
    invocations = {r["label"]: r for r in invocation_rows}
    assert len(invocations) == len(invocation_rows)
    # Retained artifacts may be copied after execution. Compare every command
    # with the recorded execution root, not the current receipt directory.
    execution_root = invocations["import"]["argv"][2]
    assert Path(execution_root).is_absolute() and Path(execution_root).name == "library"
    assert invocations["import"]["argv"][:3] == [plan["cli"], "--data", execution_root]
    extra = set()
    if plan.get("publicCorpusExact"):
        original_config = load(output / "initial-config.stdout.json")
        assert original_config["privacy"]["redactSecrets"] is True
        original_config["privacy"]["redactSecrets"] = False
        assert load(output / "config.stdout.json") == original_config
        assert load(output / "library/settings.json") == original_config
        assert (output / "library/settings.json").stat().st_mode & 0o777 == 0o600
        extra.add("initial-config")
    totals = {}
    failures = []
    warnings = {}
    models = {}
    inspected = 0
    returned_sources = 0
    for mode in ("keyword", "hybrid", "semantic"):
        accumulators = {f"{name}@{k}": [] for k in (1, 5, 10, 20, 100) for name in ("nDCG", "Recall", "Precision", "MRR")}
        for q, expected in gold.items():
            stem = output / "search" / mode / q
            observation = load(stem.with_suffix(".observation.json"))
            assert observation == invocations[f"search/{mode}/{q}"]
            stdout, stderr = stem.with_suffix(".stdout.json"), stem.with_suffix(".stderr.log")
            assert sha(stdout) == observation["stdoutSHA256"] and sha(stderr) == observation["stderrSHA256"]
            assert observation["argv"] == [plan["cli"], "--data", execution_root, "search", "--preview", "--details", "--literal", "--mode", mode, "--limit", "100", questions[q]]
            if observation["exitCode"] != 0:
                failures.append(dict(query=q, mode=mode, exitCode=observation["exitCode"]))
                ids = []
            else:
                reply = load(stdout)
                scope = reply["resolution"]["filter"]
                assert scope["query"] == questions[q] and scope["limit"] == 100
                assert not any(scope.get(key) for key in ("app", "start", "end", "kind", "tag", "speaker", "entityID", "recordingScope"))
                ids = []
                for item in reply["hits"]:
                    memory = item["memory"]
                    assert memory["id"].startswith(prefix) and math.isfinite(item["score"])
                    identity = memory["id"][len(prefix):]
                    assert identity in docs and memory["title"] == docs[identity]["title"]
                    assert memory["text"] == docs[identity]["text"] and memory["kind"] == "note" and memory["app"] == ""
                    returned_sources += 1
                    ids.append(identity)
                assert len(ids) <= 100 and len(ids) == len(set(ids))
                for warning in reply["warnings"]:
                    label = mode + ":" + warning
                    warnings[label] = warnings.get(label, 0) + 1
                label = mode + ":" + str(reply.get("modelID"))
                models[label] = models.get(label, 0) + 1
            for k in (1, 5, 10, 20, 100):
                positions = [rank for rank, identity in enumerate(ids[:k], 1) if identity in expected]
                dcg = math.fsum(1 / math.log2(rank + 1) for rank in positions)
                ideal = math.fsum(1 / math.log2(rank + 1) for rank in range(1, min(k, len(expected)) + 1))
                values = {f"nDCG@{k}": dcg / ideal, f"Recall@{k}": len(positions) / len(expected), f"Precision@{k}": len(positions) / k, f"MRR@{k}": 1 / min(positions) if positions else 0.0}
                for label, value in values.items():
                    assert math.isclose(report["metrics"][mode]["perQuery"][q][label], value, rel_tol=0, abs_tol=1e-13)
                    accumulators[label].append(value)
            inspected += 1
        assert report["metrics"][mode]["queries"] == query_count
        totals[mode] = {key: math.fsum(values) / query_count for key, values in accumulators.items()}
        for key, value in totals[mode].items():
            assert math.isclose(report["metrics"][mode]["macro"][key], value, rel_tol=0, abs_tol=1e-13)
    assert inspected == query_count * 3 and report["attempts"] == query_count * 3
    assert sorted(failures, key=lambda v: (v["query"], v["mode"])) == sorted(report["failures"], key=lambda v: (v["query"], v["mode"]))
    assert warnings == report["warnings"] and models == report["models"]
    assert set(invocations) == {"import", "before-export", "reindex", "config", "after-export"} | extra | {f"search/{m}/{q}" for m in ("keyword", "hybrid", "semantic") for q in gold}
    return dict(inspectedAttempts=inspected, exactReturnedSourceBodies=returned_sources, independentSQLiteOriginals=len(rows), queries=query_count, relevancePairs=sum(map(len, gold.values())), failedProcesses=len(failures), macro=totals, rawResultSHA256=sha(output / "result.json"), scope="Read-only actual stdout/stderr/argument and native SQLite audit, with independently recomputed label ranks and all-query denominators. No answer, desktop, timing, power or competitor ranking.")


if __name__ == "__main__":
    result = review(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
    print(json.dumps(result, indent=2))
