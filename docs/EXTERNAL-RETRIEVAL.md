# External scientific retrieval baseline

Keyword search leads the current Apple-backed configuration on this independently labeled public corpus. **All 900 attempts complete**, with no process failures or index warnings. The lower hybrid/semantic results are retained; no app default, prompt, model or fusion weight was tuned to these labels.

[Interactive review of all 300 cases](external-retrieval-review.html) · [Full metrics and qualification](../benchmarks/external-retrieval-scifact-v1.json)

| Mode | nDCG@10 | Recall@10 | Recall@100 | No labeled source in top 10 |
|---|---:|---:|---:|---:|
| Keyword | 0.679830 | 0.793278 | 0.882556 | 56/300 |
| Hybrid · Apple | 0.345740 | 0.628167 | 0.871889 | 104/300 |
| Semantic · Apple | 0.043019 | 0.068333 | 0.250667 | 279/300 |

These are macro relevance metrics against supplied labels, not answer accuracy. Unjudged records have zero gain under this protocol, rather than being proven irrelevant. All cases remain in each 300-query denominator. The result motivates checking the existing local Qwen embedding profile and the fusion behavior; neither is a measured improvement in this receipt.

## Frozen procedure

[BEIR SciFact](https://github.com/beir-cellar/beir) contributes 5,183 original scientific abstracts, 300 labeled test queries and 339 positive query/document relevance pairs. The actual files verify these counts. Original titles and abstracts occupy separate native fields; all records have one fixed date and empty app/bundle fields. Labels are never imported. Literal query content avoids desktop scope/Boolean interpretation. All three existing modes use top 100 results, with rotating mode order per query.

Ordinary JSON import and explicit Apple reindex run through the qualified `b239710` development app. Its CLI SHA-256 is `ea643453d1850ebc60038e5fa5c03db4af97062716052d4d4f34e4152c6516b1`. All 34 app files and inputs remain unchanged; strict signature is checked. Source and passage indexing complete. All 600 hybrid/semantic replies identify `apple-nl-sentence-en-v1`; none falls back or reports a coverage warning. Apple weight files are not independently fingerprinted. There is no capture, generation, paid provider, model judge or app rebuild.

The configured study explicitly disables `redactSecrets` **only in a fresh isolated public-corpus library**. Every other setting comes from the app's actual fresh configuration. Exact title/text/date/identity checks before and after remain mandatory and pass. This is a configured exact-corpus retrieval check, not a score for the app's entire default privacy/capture workflow.

[Final pre-query protocol](../benchmarks/external-retrieval-scifact-protocol-v3.json) · [Dataset source/hashes](../benchmarks/external-retrieval-scifact-source-v1.json)

The original official ZIP host fails with disconnect, HTTP2 framing and HTTP1 timeout observations retained. The primary [corpus/query mirror](https://huggingface.co/datasets/BeIR/scifact) and [label mirror](https://huggingface.co/datasets/BeIR/scifact-qrels) are instead fixed at `b3b5335604bf5ee3c4447671af975ea25143d4f5` and `2938d17dc3b09882fdb8c12bbbe2e2dc0e75a029`. Files match their published LFS/Git hashes. Equivalence to the unavailable ZIP is not claimed. The [AI2 notices](https://github.com/allenai/scifact/blob/master/LICENSE.md) distinguish claims/evidence and abstracts; the mirror card also carries its distribution notice. Attribution and source records remain with the data. The pinned developer-only Parquet reader is excluded from the app.

## Verification and retained failures

A separate program imports no runner code. It reads every actual stdout/stderr/argument record, audits all 5,183 original title/text rows directly through read-only native SQLite, and independently recomputes every per-query and macro metric. It checks the complete900-attempt denominator, query strings, top 100 bounds, duplicate/unknown IDs, configuration exception and app/input hashes. Gain follows [trec_eval's linear relevance definition](https://github.com/usnistgov/trec_eval/blob/master/m_ndcg_cut.c).

Nine offline methods pass, covering hand-calculated rank/gain/recall, missing attempts, cutoff boundaries, bad labels/results/identities and private settings creation. Two copied unmodified/restored receipts pass; six altered aggregate/query metric/raw reply/rank order/argument/native-source controls are rejected. The final native control adds a source through the actual app into an independent copy. Original run files remain unchanged.

- Initial default-policy import admits all 5,183 records but masks the public range `186 000-1 415 000` in one abstract. The exact-original gate fails before any query. All other originals remain intact; this attempt has no score.
- First explicit configuration writes settings with 0644 permissions. The app correctly refuses import before admitting records. The corrected harness creates 0600/O_EXCL/O_NOFOLLOW settings; the original gate is preserved. Both earlier protocols/source commits remain.
- A direct UPDATE in an owned SQLite control copy is refused by the native projection-function guard. It is not bypassed; the corrected sixth control uses the actual app's ordinary note command.
- First report QA checks a list before its asynchronous details-toggle completion. The same HTML passes after waiting for attachment. The failed process is stopped; the final page also improves spacing/mobile table guidance. All four final screenshots are inspected, with zero page errors, runtime requests or overflow. Copy tests use a browser-local stub and denial fallback, without the general OS clipboard.
- A completed single archive exceeds its local 90 MiB packaging guard. Exact entries are repacked into two standard ZIP parts, each below 50 MiB; every archived hash and CRC is verified. No data/model/test rerun is substituted.

## Raw evidence and reproduction

Extract [raw CLI replies](../benchmarks/external-retrieval-scifact-raw-v1.zip) and [inputs/native records/audit support](../benchmarks/external-retrieval-scifact-support-v1.zip) into the same new directory. The identical full manifest in each ZIP describes the combined tree. Together, the parts retain all 900 replies, original corpus/labels, original native SQLite, failed setup receipts, independent reviewers and altered inputs. App executables, model weights, reader binaries, transient sidecars and duplicate native control database are omitted. The qualification JSON records both SHA-256 values and sizes.

```sh
python3 scripts/test-external-retrieval.py
python3 scripts/external-retrieval.py prepare --public-corpus-exact --corpus CORPUS_JSONL --queries QUERIES_JSONL --qrels TEST_TSV --source-receipt SOURCE_RECEIPT_JSON --oswind QUALIFIED_APP_CLI --expected-cli-sha256 EXPECTED_HASH --output NEW_PREPARED_DIR
python3 scripts/external-retrieval.py run --prepared PREPARED_DIR --output NEW_RUN_DIR
python3 scripts/review-external-retrieval.py PREPARED_DIR RUN_DIR
```

The mirror's two Parquet inputs can be converted using the existing hash-pinned reader requirements and Python 3.12. The measured protocol binds exact input/app/program bytes; another preparation or qualified app is a separate result. Retained-copy review compares recorded execution arguments with their original execution root and reads originals from the current receipt copy.

This public scientific retrieval transfer check does not establish natural desktop-history quality, scientific verification, answer faithfulness, controlled latency/energy, competitor superiority or a whole-product ranking. The host is observed afterward as M5 Max/128 GiB/macOS 26.6.2; this is not a before/after hardware-drift audit. All 83 feature statuses remain unchanged. Wider retrieval/answer evaluation, continuous capture/energy, physical sync, distribution and full-v0/top-three gates remain open.
