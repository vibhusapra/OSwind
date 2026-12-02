#!/usr/bin/env python3
"""Freeze and evaluate a public relevance corpus through an existing OSwind CLI.

No capture, provider keys, downloads, model changes or app builds. Prepare accepts
already downloaded JSONL/TSV inputs; run creates an isolated library. Labels are
never imported. This is retrieval only, not answer or desktop-product accuracy.
"""
import argparse
import collections
from datetime import datetime
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import time

MODES = ("keyword", "hybrid", "semantic")
KS = (1, 5, 10, 20, 100)
DATASETS = {
    "scifact-test": ("BEIR SciFact test", 5183, 1109, 300, "scifact-"),
    "cqadupstack-webmasters-test": ("BEIR CQADupStack webmasters test", 17405, 506, 506, "cqa-webmasters-"),
}


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def write(path, value):
    Path(path).write_text(json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n")


def read(path):
    return json.loads(Path(path).read_text())


def public_corpus_settings(settings):
    """The benchmark's explicit public-data exception, in its new root only."""
    result = json.loads(json.dumps(settings))
    if not isinstance(result.get("privacy", {}).get("redactSecrets"), bool):
        raise ValueError("Expected actual complete default privacy configuration")
    result["privacy"]["redactSecrets"] = False
    return result


def write_private_settings(path, settings):
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "w") as f:
        json.dump(settings, f, ensure_ascii=False, allow_nan=False)
        f.write("\n")


def records(path):
    path = Path(path)
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 32 * 1024 * 1024:
        raise ValueError("Expected a bounded regular JSONL input")
    values = [json.loads(line) for line in path.read_text().splitlines() if line.strip()]
    ids = [v.get("_id") for v in values]
    if not values or any(not isinstance(x, str) or not x.isascii() or not x.isdigit() for x in ids) or len(set(ids)) != len(ids):
        raise ValueError("Missing, duplicate or unsupported public corpus IDs")
    return {v["_id"]: v for v in values}


def labels(path, corpus, queries):
    lines = Path(path).read_text().splitlines()
    if lines[0].split("\t") != ["query-id", "corpus-id", "score"]:
        raise ValueError("Unexpected qrels header")
    result = {}
    for line in lines[1:]:
        q, d, score = line.split("\t")
        score = int(score)
        if q not in queries or d not in corpus or score <= 0 or d in result.get(q, {}):
            raise ValueError("Unknown, duplicate or nonpositive relevance label")
        result.setdefault(q, {})[d] = score
    if not result:
        raise ValueError("No relevance labels")
    return result


def score(qrels, rankings, corpus_ids):
    if not qrels or set(rankings) != set(qrels):
        raise ValueError("Missing or unexpected query results")
    result = {}
    per_query = {}
    for q, gold in qrels.items():
        ranking = rankings[q]
        if not isinstance(ranking, list) or len(ranking) > 100 or len(set(ranking)) != len(ranking) or any(d not in corpus_ids for d in ranking):
            raise ValueError("Unknown, duplicate or excessive returned IDs")
        if not gold or any(d not in corpus_ids or not isinstance(v, int) or isinstance(v, bool) or v <= 0 for d, v in gold.items()):
            raise ValueError("Invalid relevance labels")
        metrics = {}
        for k in KS:
            found = ranking[:k]
            gains = [gold.get(d, 0) for d in found]
            # BEIR/trec_eval uses linear relevance gain, discounted by log2(rank+1).
            dcg = sum(gain / math.log2(i + 2) for i, gain in enumerate(gains))
            ideal = sum(gain / math.log2(i + 2) for i, gain in enumerate(sorted(gold.values(), reverse=True)[:k]))
            relevant = [i + 1 for i, d in enumerate(found) if d in gold]
            metrics[f"nDCG@{k}"] = dcg / ideal
            metrics[f"Recall@{k}"] = len(relevant) / len(gold)
            metrics[f"Precision@{k}"] = len(relevant) / k
            metrics[f"MRR@{k}"] = 1 / relevant[0] if relevant else 0.0
        per_query[q] = metrics
    for key in next(iter(per_query.values())):
        result[key] = sum(x[key] for x in per_query.values()) / len(per_query)
    return {"queries": len(qrels), "macro": result, "perQuery": per_query}


def bundle_files(cli):
    app = Path(cli).resolve().parents[2]
    if app.suffix != ".app":
        raise ValueError("Use the existing packaged app's oswindctl")
    return app, {str(p.relative_to(app)): digest(p) for p in app.rglob("*") if p.is_file()}


def prepare(args):
    corpus, queries = records(args.corpus), records(args.queries)
    qrels = labels(args.qrels, corpus, queries)
    dataset, corpus_count, query_count, labeled_count, prefix = DATASETS[args.dataset]
    if (len(corpus), len(queries), len(qrels)) != (corpus_count, query_count, labeled_count):
        raise ValueError("This protocol requires the complete " + dataset + " corpus and query/label split")
    app, files = bundle_files(args.oswind)
    if digest(args.oswind) != args.expected_cli_sha256:
        raise ValueError("CLI does not match its declared qualified package")
    out = Path(args.output).resolve()
    out.mkdir()
    for src, name in [(args.corpus, "corpus.jsonl"), (args.queries, "queries.jsonl"), (args.qrels, "test.tsv"), (args.source_receipt, "source-receipt.json")]:
        shutil.copyfile(src, out / name)
    memories = []
    for identity, item in sorted(corpus.items(), key=lambda x: int(x[0])):
        if not isinstance(item.get("text"), str) or not isinstance(item.get("title"), str):
            raise ValueError("Invalid corpus title/text")
        memories.append(dict(id=prefix + identity, timestamp="2001-01-01T00:00:00Z", kind="note", app="", bundleID="", title=item["title"], text=item["text"], regions=[], favorite=False, tags=[]))
    write(out / "import.json", memories)
    protocol = dict(dataset=dataset, datasetKey=args.dataset, nativeIDPrefix=prefix, corpus=len(corpus), queries=len(qrels), relevancePairs=sum(map(len, qrels.values())), modes=MODES, k=KS,
                    runnerSHA256=digest(__file__),
                    publicCorpusExact=args.public_corpus_exact,
                    cli=str(Path(args.oswind).resolve()), cliSHA256=digest(args.oswind), app=str(app), appFiles=files,
                    inputs={p.name: digest(p) for p in out.iterdir() if p.is_file()},
                    procedure="Ordinary JSON import; verify complete exported original title/text. PublicCorpusExact explicitly disables redactSecrets only in a fresh isolated public-corpus root; otherwise defaults apply. Explicit Apple reindex before all searches. Fixed timestamp and empty app/bundle fields for all abstracts. Original title and abstract stay in separate native fields. Literal query content avoids desktop scope/Boolean syntax. Top100 preview/details; rotate mode order by query; all published labels and all three modes, no selection or tuning. A failed process contributes an empty ranking and remains counted. Changed/unknown source payloads invalidate qualification.",
                    limits="Independent public relevance retrieval, not natural desktop history, medical advice, answer faithfulness, capture, controlled timing/power, competitor or whole-product ranking. No generation or judge model.")
    write(out / "protocol.json", protocol)
    print(json.dumps({"prepared": str(out), "protocolSHA256": digest(out / "protocol.json"), "corpus": len(corpus), "queries": len(qrels)}))


def run(args):
    prepared = Path(args.prepared).resolve()
    protocol = read(prepared / "protocol.json")
    if digest(__file__) != protocol["runnerSHA256"]:
        raise ValueError("Prepared runner changed")
    for name, expected in protocol["inputs"].items():
        if digest(prepared / name) != expected:
            raise ValueError("Prepared input changed")
    app, files = bundle_files(protocol["cli"])
    if files != protocol["appFiles"]:
        raise ValueError("Qualified app changed")
    corpus, queries = records(prepared / "corpus.jsonl"), records(prepared / "queries.jsonl")
    qrels = labels(prepared / "test.tsv", corpus, queries)
    out = Path(args.output).resolve()
    out.mkdir()
    library = out / "library"
    env = {k: os.environ[k] for k in ("PATH", "HOME", "TMPDIR", "LANG", "__CF_USER_TEXT_ENCODING") if k in os.environ}
    invocations = []

    def command(label, values, timeout=180):
        dest = out / label
        dest.parent.mkdir(parents=True, exist_ok=True)
        stdout, stderr = dest.with_suffix(".stdout.json"), dest.with_suffix(".stderr.log")
        argv = [protocol["cli"], "--data", str(library), *values]
        start = time.monotonic()
        with stdout.open("xb") as a, stderr.open("xb") as b:
            process = subprocess.Popen(argv, env=env, stdout=a, stderr=b)
            try:
                status = process.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                process.terminate()
                try:
                    process.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
                status = "timeout"
        item = dict(label=label, argv=argv, exitCode=status, seconds=time.monotonic() - start, stdoutSHA256=digest(stdout), stderrSHA256=digest(stderr))
        invocations.append(item)
        write(dest.with_suffix(".observation.json"), item)
        return status, stdout

    if protocol["publicCorpusExact"]:
        status, initial_config = command("initial-config", ["config"])
        if status != 0:
            raise RuntimeError("Fresh benchmark default configuration unavailable")
        write_private_settings(library / "settings.json", public_corpus_settings(read(initial_config)))
    status, _ = command("import", ["import", str(prepared / "import.json"), "--json"], timeout=3600)
    if status != 0:
        raise RuntimeError("Import failed; retained raw process output")
    status, exported = command("before-export", ["export", str(out / "before-export.json")])
    if status != 0:
        raise RuntimeError("Export failed")
    original = read(prepared / "import.json")
    def verify_export(path):
        exported = read(path)
        expected = {v["id"]: v for v in original}
        actual = {v["id"]: v for v in exported}
        if len(exported) != len(expected) or set(actual) != set(expected):
            raise ValueError("Stored corpus identity/count changed")
        for identity, memory in actual.items():
            for field in ("title", "text", "app", "bundleID", "kind"):
                if memory.get(field) != expected[identity][field]:
                    raise ValueError("Ordinary import changed original corpus field: " + identity + ":" + field)
            if datetime.fromisoformat(memory["timestamp"].replace("Z", "+00:00")) != datetime.fromisoformat(expected[identity]["timestamp"].replace("Z", "+00:00")):
                raise ValueError("Stored source date changed")
            if any(memory.get(field) for field in ("imagePath", "audioPath", "videoPath", "transcript", "visualRecording")):
                raise ValueError("Unexpected captured/media source")
        return actual
    actual = verify_export(out / "before-export.json")
    status, _ = command("reindex", ["reindex", "--provider", "apple"], timeout=7200)
    if status != 0:
        raise RuntimeError("Apple reindex failed; no complete-index result")
    command("config", ["config"])
    rankings = {mode: {} for mode in MODES}
    errors = []
    warnings = collections.Counter()
    model_ids = collections.Counter()
    for i, identity in enumerate(sorted(qrels, key=int)):
        text = queries[identity]["text"]
        for j in range(len(MODES)):
            mode = MODES[(i + j) % len(MODES)]
            status, stdout = command(f"search/{mode}/{identity}", ["search", "--preview", "--details", "--literal", "--mode", mode, "--limit", "100", text])
            if status != 0:
                errors.append(dict(query=identity, mode=mode, exitCode=status))
                rankings[mode][identity] = []
                continue
            response = read(stdout)
            hits = response["hits"]
            returned = []
            for hit in hits:
                memory = hit["memory"]
                source = actual.get(memory["id"])
                if source is None or memory.get("title") != source["title"] or not math.isfinite(hit["score"]):
                    raise ValueError("Unexpected returned source or score")
                returned.append(memory["id"].removeprefix(protocol.get("nativeIDPrefix", "scifact-")))
            rankings[mode][identity] = returned
            for warning in response["warnings"]:
                warnings[mode + ":" + warning] += 1
            model_ids[mode + ":" + str(response.get("modelID"))] += 1
        if (i + 1) % 25 == 0:
            print(json.dumps({"completedQueries": i + 1, "total": len(qrels), "failedProcesses": len(errors)}), flush=True)
    command("after-export", ["export", str(out / "after-export.json")])
    verify_export(out / "after-export.json")
    for name, expected in protocol["inputs"].items():
        if digest(prepared / name) != expected:
            raise ValueError("Prepared input changed during evaluation")
    if bundle_files(protocol["cli"])[1] != files:
        raise ValueError("App changed during evaluation")
    if digest(__file__) != protocol["runnerSHA256"]:
        raise ValueError("Runner changed during evaluation")
    write(out / "rankings.json", rankings)
    write(out / "invocations.json", invocations)
    result = dict(state="completed" if not errors else "completed-with-process-errors", protocolSHA256=digest(prepared / "protocol.json"), cliSHA256=protocol["cliSHA256"],
                  corpus=len(corpus), queries=len(qrels), attempts=len(qrels) * len(MODES), failures=errors, warnings=dict(warnings), models=dict(model_ids),
                  metrics={mode: score(qrels, rankings[mode], set(corpus)) for mode in MODES},
                  beforeAfterExactOriginalsVerified=True, appAndInputHashesUnchanged=True, limits=protocol["limits"])
    write(out / "result.json", result)
    print(json.dumps({k: v for k, v in result.items() if k != "metrics"}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    p = sub.add_parser("prepare")
    for name in ("corpus", "queries", "qrels", "source-receipt", "oswind", "expected-cli-sha256", "output"):
        p.add_argument("--" + name, required=True)
    p.add_argument("--dataset", choices=DATASETS, default="scifact-test", help="Require the complete declared corpus and published split; defaults to the original SciFact protocol")
    p.add_argument("--public-corpus-exact", action="store_true", help="Disable secret-pattern redaction only in the newly created public benchmark root; app defaults remain unchanged")
    p = sub.add_parser("run")
    p.add_argument("--prepared", required=True)
    p.add_argument("--output", required=True)
    args = parser.parse_args()
    {"prepare": prepare, "run": run}[args.action](args)


if __name__ == "__main__":
    main()
