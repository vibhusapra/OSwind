#!/usr/bin/env python3
"""Offline relevance scoring/admission controls; no corpus download or models."""
import importlib.util
import math
import json
from pathlib import Path
import tempfile
import unittest
import argparse
import contextlib
import io

spec = importlib.util.spec_from_file_location("external_retrieval", Path(__file__).with_name("external-retrieval.py"))
subject = importlib.util.module_from_spec(spec)
spec.loader.exec_module(subject)


class RelevanceContracts(unittest.TestCase):
    def test_settings_are_private_at_creation_and_existing_files_are_refused(self):
        with tempfile.TemporaryDirectory() as root:
            p = Path(root) / "settings.json"
            subject.write_private_settings(p, {"owned": True})
            self.assertEqual(p.stat().st_mode & 0o777, 0o600)
            self.assertEqual(json.loads(p.read_text()), {"owned": True})
            with self.assertRaises(FileExistsError):
                subject.write_private_settings(p, {"overwrite": True})
            self.assertEqual(json.loads(p.read_text()), {"owned": True})

    def test_explicit_public_setting_does_not_mutate_or_replace_other_policy(self):
        original = {"privacy": {"redactSecrets": True, "excludedApps": ["owned-excluded"], "requireBrowserPrivacyProof": True}, "search": {"provider": "apple"}, "captureOnLaunch": False}
        changed = subject.public_corpus_settings(original)
        self.assertTrue(original["privacy"]["redactSecrets"])
        self.assertFalse(changed["privacy"]["redactSecrets"])
        changed["privacy"]["redactSecrets"] = True
        self.assertEqual(changed, original)
        with self.assertRaises(ValueError):
            subject.public_corpus_settings({})

    def test_rank_and_complete_multi_document_denominator(self):
        result = subject.score({"q": {"a": 1, "b": 1}}, {"q": ["x", "a"]}, {"a", "b", "x"})
        m = result["macro"]
        self.assertEqual(m["Recall@1"], 0)
        self.assertEqual(m["Recall@5"], .5)
        self.assertEqual(m["Precision@5"], .2)
        self.assertEqual(m["MRR@5"], .5)
        self.assertAlmostEqual(m["nDCG@5"], (1 / math.log2(3)) / (1 + 1 / math.log2(3)))

    def test_empty_attempt_remains_in_macro_denominator(self):
        result = subject.score({"q1": {"a": 1}, "q2": {"b": 1}}, {"q1": ["a"], "q2": []}, {"a", "b"})
        self.assertEqual(result["queries"], 2)
        self.assertEqual(result["macro"]["Recall@100"], .5)
        self.assertEqual(result["macro"]["nDCG@10"], .5)

    def test_linear_graded_gain(self):
        result = subject.score({"q": {"a": 2, "b": 1}}, {"q": ["b", "a"]}, {"a", "b"})
        self.assertAlmostEqual(result["macro"]["nDCG@5"], (1 + 2 / math.log2(3)) / (2 + 1 / math.log2(3)))

    def test_cutoff_does_not_count_later_relevance(self):
        corpus = {str(i) for i in range(100)}
        result = subject.score({"q": {"99": 1}}, {"q": list(map(str, range(100)))}, corpus)
        self.assertEqual(result["macro"]["Recall@20"], 0)
        self.assertEqual(result["macro"]["MRR@100"], .01)

    def test_rejects_missing_extra_duplicate_unknown_and_oversized_results(self):
        for result in ({}, {"q": [], "other": []}, {"q": ["a", "a"]}, {"q": ["unknown"]}, {"q": list(map(str, range(101)))}):
            with self.subTest(result=result), self.assertRaises(ValueError):
                subject.score({"q": {"a": 1}}, result, {"a", *map(str, range(101))})

    def test_rejects_empty_unknown_and_nonpositive_labels(self):
        for labels in ({}, {"q": {}}, {"q": {"unknown": 1}}, {"q": {"a": 0}}, {"q": {"a": True}}):
            with self.subTest(labels=labels), self.assertRaises(ValueError):
                subject.score(labels, {q: [] for q in labels}, {"a"})

    def test_complete_technical_domain_preparation_preserves_ids_and_original_fields(self):
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder);corpus=root/"corpus.jsonl";queries=root/"queries.jsonl";qrels=root/"qrels.tsv"
            # Full declared cardinalities, tiny authored source bodies; no download/model.
            corpus.write_text("".join(json.dumps({"_id":str(i),"title":"Owned title "+str(i),"text":"Original body "+str(i)})+"\n" for i in range(17405)))
            queries.write_text("".join(json.dumps({"_id":str(i),"title":"","text":"Owned question "+str(i)})+"\n" for i in range(506)))
            qrels.write_text("query-id\tcorpus-id\tscore\n"+"".join(f"{i}\t{i}\t1\n" for i in range(506)))
            source=root/"source.json";source.write_text('{"authored":true}')
            cli=root/"Owned.app/Contents/MacOS/oswindctl";cli.parent.mkdir(parents=True);cli.write_text("Authored pin only; never executed")
            args=argparse.Namespace(corpus=str(corpus),queries=str(queries),qrels=str(qrels),source_receipt=str(source),oswind=str(cli),expected_cli_sha256=subject.digest(cli),output=str(root/"prepared"),public_corpus_exact=False,dataset="cqadupstack-webmasters-test")
            with contextlib.redirect_stdout(io.StringIO()):subject.prepare(args)
            plan=json.loads((root/"prepared/protocol.json").read_text());memories=json.loads((root/"prepared/import.json").read_text())
            self.assertEqual((plan["corpus"],plan["queries"]),(17405,506));self.assertEqual(plan["nativeIDPrefix"],"cqa-webmasters-")
            self.assertEqual(memories[0]["id"],"cqa-webmasters-0");self.assertEqual(memories[-1]["id"],"cqa-webmasters-17404")
            for i,memory in enumerate(memories):
                self.assertEqual((memory["title"],memory["text"]),("Owned title "+str(i),"Original body "+str(i)))
            self.assertFalse(plan["publicCorpusExact"])
            # Omitting a source must reject before creating a prepared output.
            corpus.write_text("\n".join(corpus.read_text().splitlines()[:-1])+"\n");args.output=str(root/"missing-source")
            with self.assertRaises(ValueError):subject.prepare(args)
            self.assertFalse((root/"missing-source").exists())

    def test_duplicate_corpus_and_bad_qrels_are_rejected(self):
        with tempfile.TemporaryDirectory() as root:
            p = Path(root) / "corpus.jsonl"
            p.write_text('{"_id":"1"}\n{"_id":"1"}\n')
            with self.assertRaises(ValueError):
                subject.records(p)
            p.write_text('{"_id":"../1"}\n')
            with self.assertRaises(ValueError):
                subject.records(p)
            p.write_text("query-id\tcorpus-id\tscore\nq\td\t1\nq\td\t1\n")
            with self.assertRaises(ValueError):
                subject.labels(p, {"d": {}}, {"q": {}})


if __name__ == "__main__":
    unittest.main()
