# OpenRecall retrieval components, with full-product failures retained

[Interactive complete comparison](openrecall-retrieval-review.html) · [Full metrics and 506 cases](../benchmarks/openrecall-retrieval-components-v1.json) · [Raw archive index](../benchmarks/openrecall-retrieval-raw-v1.json).

Checked December 2, 2026. This adds an actual external component run to the existing complete OSwind technical comparison. It does not qualify a working OpenRecall installation or establish a desktop-product ranking. OSwind app code, model defaults and all 83 feature states are unchanged.

## Three outcomes with separate scopes

1. **Standard unmodified installation fails.** Pinned OpenRecall commit [`62303e09bfd2491907e788ac5cbbdc21e73bd323`](https://github.com/openrecall/openrecall/tree/62303e09bfd2491907e788ac5cbbdc21e73bd323), Python 3.11.11, fresh environment, ordinary `uv pip install` of the local unmodified package. Its `torch==2.8.0` conflicts with `torchvision==0.17.0`, which requires Torch 2.2.0. No forced dependency resolution is accepted as a standard install.
2. **The original route fails in an isolated component environment.** Original retrieval pins are installed separately: Flask 3.0.3, NumPy 1.26.4, sentence-transformers 3.0.0, Torch 2.8.0. All transitive versions are retained. Unrelated OCR, vision and platform-capture dependencies are excluded. The real MiniLM model loads on `mps:0`; all authored vectors are finite and nonzero. Native DB APIs return 384 float32 values, while the original `/search` route reinterprets them as 192 float64 values. The Flask test-client request returns HTTP 500; calling the same original route under a request context raises the retained 384/192 shape error. The screenshot module is an unused refusal sentinel, preventing OCR initialization and capture. No server or capture thread starts. This is a disclosed route probe, not an unmodified full-product launch.
3. **Native retrieval components complete the whole public benchmark.** The unchanged NLP/database/cosine APIs process all 17,405 original CQADupStack webmasters documents and all 506 test questions, with 1,395 labels. There is no patched route or product score for the failed route. The scored path calls native components directly.

## Fixed component protocol

Selection is recorded before corpus inference. The original source clone and model files remain unchanged afterward. Public [`all-MiniLM-L6-v2`](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2) revision `1110a243fdf4706b3f48f1d95db1a4f5529b4d41` is downloaded to a dedicated cache; its offline `main` reference is deliberately pinned to that revision so the original model-name loading code remains unchanged. Twelve files, 91,617,680 bytes, are hashed before inference and reverified afterward. The model genuinely runs on the local MPS device.

Each source uses its original body in one native `get_embedding` call, matching native screenshot ingestion. Nonblank lines are encoded and averaged by the original function. The original title is retained separately in the native DB and does not become embedding input. Unique timestamps, required by the native DB schema, use deterministic offsets from January 1, 2001 in sorted document-ID order. OSwind's prior corpus used a shared fixed timestamp; no time filters are applied here.

Each original query uses the same native embedding API, then native cosine calls against every stored entry. The original DB timestamp-descending order and reverse NumPy argsort determine result order. All 8,806,930 scores, all query vectors, the native DB and the top 100 results are retained. Console progress is suppressed through the SentenceTransformer logger only; native function source remains unchanged.

The same complete dataset and the exact previously qualified `6de51f7` OSwind Apple/Qwen profiles are reused. OSwind is not reindexed, retuned or re-executed for this experiment. The component model, input preprocessing and score search differ from OSwind's complete profiles, so this is not a model-only causal comparison.

| Profile | nDCG@10 | Recall@10 | Recall@100 |
| --- | ---: | ---: | ---: |
| OSwind Qwen hybrid | 0.438893 | 0.531066 | 0.787159 |
| OSwind Qwen semantic | 0.428319 | 0.527509 | 0.787159 |
| OpenRecall MiniLM components | 0.377733 | 0.477343 | 0.764445 |
| OSwind keywords | 0.314124 | 0.391205 | 0.587719 |
| OSwind Apple hybrid | 0.196199 | 0.330440 | 0.544168 |
| OSwind Apple semantic | 0.020326 | 0.034908 | 0.082175 |

Qwen hybrid improves 139 questions, regresses 75 and ties 292 relative to MiniLM components. Every case and original-source link is visible in the report. Macro averages use all 506 queries; unjudged documents receive zero relevance. Scores measure source retrieval, not generated answers.

## Independent checks and reproduction

The component reader imports no native NLP, model, collector or scorer. It checks original DB titles/bodies, native row/timestamp mappings, stored-vector hashes, finite nonzero vectors, every original executed query, every raw cosine and top-100 order. Independent float64 cosine recomputation differs from native float32 results by at most `1.648352180305679e-07`. Equal-score NumPy quicksort ties are allowed; ordering and candidate exclusion still have to satisfy the retained scores.

The comparison reader additionally recomputes every relevance metric for all 3,036 retained OSwind native attempts. It verifies that all 506 keyword orders match. Original OSwind CLI replies, native DB/passage vectors and actual package checks remain in the separately published [complete technical archive](../benchmarks/technical-retrieval-raw-v1.json); this archive retains their rankings/results and qualification reference, rather than duplicating those large databases.

Four deliberately altered overlays reject after their changed process hashes are updated: native body replacement, executed question replacement, forged raw cosine and reordered top results. An untouched overlay passes. All original files remain unchanged. These checks are evidence validation, not authentication against a wholly rewritten archive.

Join the two numbered archive parts in filename order, extract the TAR.XZ and run from the extracted directory with Python 3 plus NumPy:

```sh
python source-programs/review-openrecall-comparison.py \
  --root . --prepared inputs --output review.json
```

The actual public parts are rejoined and freshly extracted; every entry hash and the offline comparison pass. No model, server, network or OSwind app is required for that reader. The archive contains all unmodified tracked OpenRecall source and its AGPLv3 license, selected original public inputs, DB/vectors/scores, complete dependency/probe/process logs, model file hashes, environment freeze, controls and source programs. Installed environments, model weights, caches, private response headers and duplicate altered databases are excluded. No OpenRecall code or dependency enters the OSwind app.

The first archive-stager attempt refused before creating an archive because its credential-marker loop referenced an undefined variable. The corrected loop scans each selected file against each marker. This packaging error changes no product, inference or score. The first fresh-reader wrapper resolved the environment Python symlink to a base interpreter without NumPy and refused before validation; invoking the absolute environment path without resolving its symlink passes with the same reader and data. Desktop 1600×1000 and narrow 390×844 review checks verify 506 cases, outcome counts, no-result state, regression ordering, source links, no overflow, no script errors and no remote requests. Five saved screenshots are separately opened and visually inspected.

## Practical limits

MiniLM's primary model card explicitly lists Stack Exchange and duplicate-question training. No training-set decontamination is established for any compared model. These labels do not demonstrate unseen-domain generalization or personal desktop memory quality. Component wall time is diagnostic only: capture, OCR, native UI, OSwind indexing and OSwind query execution are not paired, so no speed, throughput, battery or energy claim follows. Full-product installation/route availability, natural 24-hour capture, generated-answer grounding and broader vendor benchmarks remain open.

The [BEIR dataset card](https://huggingface.co/datasets/BeIR/cqadupstack/blob/main/README.md) declares CC BY-SA 4.0. Original post IDs preserve attribution through `https://webmasters.stackexchange.com/questions/{ID}`. Source and dataset licenses remain distinct from the OSwind app's license.
