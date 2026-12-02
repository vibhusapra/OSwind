# External retrieval baseline — running, no score yet

The current development app is being checked against independently published relevance labels, beyond OSwind's authored fixtures. This does not change app code, model defaults or feature statuses.

## Frozen input and protocol

- [BEIR SciFact](https://github.com/beir-cellar/beir) test: 5,183 scientific abstracts, 300 queries and 339 positive query/document relevance pairs, verified from the actual input files.
- Complete corpus and all labeled test queries; no sampled or removed cases. Three existing modes: keyword, hybrid and semantic, each with top100 results. Original query strings use literal content mode so scientific claims do not become desktop scope or Boolean operators.
- Ordinary app JSON import in a fresh isolated public-corpus root, with only `redactSecrets` explicitly disabled, followed by exact title/text/date/identity export checks and explicit Apple reindex. This benchmark exception is saved only in its new root; app defaults and the user library remain unchanged. Fixed identical timestamps and empty app/bundle fields; original titles and abstracts remain in separate native fields. The relevance labels never enter the library.
- Current qualified `b239710` app, packaged CLI SHA-256 `ea643453d1850ebc60038e5fa5c03db4af97062716052d4d4f34e4152c6516b1`; all34 bundle files frozen and strict signature checked. No production rebuild, capture, provider key, generation or judge model.
- Recall, precision, nDCG and reciprocal rank at1/5/10/20/100. Missing/failed attempts stay in the complete query denominator. Unknown/duplicate/excessive returned IDs invalidate qualification. Relevance gain follows [trec_eval's documented linear gain](https://github.com/usnistgov/trec_eval/blob/master/m_ndcg_cut.c).

[Exact configured pre-query protocol](../benchmarks/external-retrieval-scifact-protocol-v3.json) · [Initial default-policy protocol](../benchmarks/external-retrieval-scifact-protocol-v1.json) · [Dataset origin and hashes](../benchmarks/external-retrieval-scifact-source-v1.json)

The original official ZIP download failed with disconnect/framing/timeout observations retained locally. The primary project's Hugging Face [corpus/query mirror](https://huggingface.co/datasets/BeIR/scifact) and [label mirror](https://huggingface.co/datasets/BeIR/scifact-qrels) were instead pinned to commits `b3b5335604bf5ee3c4447671af975ea25143d4f5` and `2938d17dc3b09882fdb8c12bbbe2e2dc0e75a029`. File content matches their published LFS/Git hashes. Equivalence to the unavailable ZIP is not claimed. The upstream [source/attribution notices](https://github.com/allenai/scifact/blob/master/LICENSE.md) distinguish claims/evidence and abstracts; the mirror's dataset card also carries its distribution notice. Corpus files and developer-only Parquet reader remain outside the app.

## Verification and remaining work

Nine offline methods pass: hand-calculated rank/graded-gain and multi-document recall, empty-attempt denominators, cutoff boundaries, missing/extra/duplicate/unknown/excessive results, invalid labels, malformed input identities and exact isolation of the public-corpus policy override, owner-only settings creation and refusal to overwrite existing files. The separate reviewer imports no runner code; it reads actual CLI replies/arguments and native SQLite originals and independently recomputes all scores.

The initial default-policy import completes all5,183 records but fails the exact-original gate: a public numeric range `186 000-1 415 000` in one abstract is masked by the default secret-pattern detector. Exactly one source text changes; the other5,182 titles/texts remain intact. No query runs and no score is computed for this failed setup. Its complete outputs and the unchanged initial protocol/source commit9bbc58a remain retained. The gate is not relaxed. A separate configured protocol explicitly disables that detector for this public dataset only and starts in a fresh root.

The first configured setup is refused before import because the harness writes settings with mode0644; the app correctly requires an owned private regular file. This is a harness error, not a product regression. Its exact protocol/source commitf3bb7e8 and logs remain retained. The corrected writer creates a new file with mode0600 and refuses existing files; a separate v3 protocol is frozen before any query.

The corrected configured import/evaluation is pending. No retrieval score, answer accuracy or competitor comparison is published yet. After completion: run the independent reviewer, reject altered-record controls, inspect misses and warnings, and publish raw receipts and results. Do not restart the existing process or change its frozen runner while it is active.

This is a scientific-abstract retrieval transfer check. It does not measure natural desktop-history quality, scientific claim verification, medical correctness, answer faithfulness, capture, controlled latency/energy or a whole-product ranking. Existing desktop/energy/physical-sync/distribution/full-v0 gates remain open.

## Local reproduction

The preparation step consumes already downloaded JSONL corpus/query records and the original TSV relevance file; the evaluation itself has no download dependency. Use a Python environment with the existing pinned Parquet reader requirements only to convert the mirror's two Parquet files to JSONL.

```sh
python3 scripts/test-external-retrieval.py
python3 scripts/external-retrieval.py prepare --public-corpus-exact --corpus CORPUS_JSONL --queries QUERIES_JSONL --qrels TEST_TSV --source-receipt SOURCE_RECEIPT_JSON --oswind QUALIFIED_APP_CLI --expected-cli-sha256 EXPECTED_HASH --output NEW_PREPARED_DIR
python3 scripts/external-retrieval.py run --prepared PREPARED_DIR --output NEW_RUN_DIR
python3 scripts/review-external-retrieval.py PREPARED_DIR RUN_DIR
```

The running study uses the frozen paths/hashes in its receipt. Reproduction with a different qualified app, dataset transform or preparation program is a separate protocol/result.
