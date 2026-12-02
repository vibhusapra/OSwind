# Native indexing trace and batch-size experiment

**The existing 16-source rebuild budget is unchanged.** A complete native trace identifies where this particular run spent time. A separate exploratory 16/32-item API comparison produces identical vectors but inconsistent timing direction, so it does not justify a product optimization.

[Machine-readable receipt](../benchmarks/index-runtime-diagnostics-v1.json) · [Complete offline archive](../benchmarks/index-runtime-diagnostics-raw-v1.tar.xz)

## Complete native trace

The normal `6de51f7` development app indexes all **5,183 original SciFact abstracts** with the existing Qwen3 Embedding 0.6B profile. A fresh owned library is cloned through SQLite's read-only backup API from the earlier Apple baseline. Import is not run or timed. Existing private history and application settings are not changed.

A loopback observer forwards unmodified requests and responses to the existing Ollama 0.40.8 server. Its complete trace contains 1,623 HTTP requests: 541 embedding requests, with 5,899 inputs (one identity probe, 5,183 source inputs and 715 passage inputs). The native index ends with 5,183 source vectors, 5,183 passage manifests and 715 passage vectors. All 5,898 stored vectors have 1,024 finite, normalized components and the exact observed model identity.

The native process completes in **138.057 seconds**. Observed upstream embedding calls account for 119.824 seconds; all observed upstream requests account for 129.898 seconds. These intervals include server and transport work. They are not per-operation GPU timings, watts or a controlled CPU/model causal decomposition. The proxy buffers responses and adds overhead. This single run cannot establish a speedup over the earlier retrieval study, whose cache, scheduling and host conditions differ.

The independent reader reconstructs every embedding input and request order from the original corpus, including native UTF-16 passage ranges. It validates all original stored source bodies, vector dimensions/norms, manifests, exact model observations, process output hashes and timing arithmetic without importing the collector. The original source database and all 34 packaged app files are unchanged. This trace checks the server-reported model digest; it does not repeat the earlier study’s three weight-blob file checks. Portable replay verifies actual app files only when an explicit `--app` is supplied.

## Larger batches: retain the negative outcome

Before changing native code, a fixed sequence `[16, 32, 32, 16, 32, 16, 16, 32]` sends the same first 512 public texts in original-ID order. It preserves the client's pre/post model checks and input formatting. No query labels select the texts. A 32-input warmup precedes the sequence.

| Trial | Batch size | Observed seconds |
| --- | ---: | ---: |
| 1 | 16 | 80.187 |
| 2 | 32 | 49.252 |
| 3 | 32 | 48.708 |
| 4 | 16 | 48.348 |
| 5 | 32 | 73.465 |
| 6 | 16 | 23.320 |
| 7 | 16 | 11.324 |
| 8 | 32 | 11.437 |

The first four-run block has 16/32 medians of 64.268/48.980 seconds; the second has 17.322/42.451 seconds. The timing direction reverses. Every one of the **4,096 retained vectors** exactly matches its corresponding first-trial vector. Numerical consistency passes, while the proposed requirement that 32 outperform 16 in both blocks fails. Host activity, sleep, cache and thermal state are not controlled or fully traced. The study does not assign the drift's cause or establish statistical significance.

The original protocol was saved before requests. A separate decision gate was saved after the first three aggregate durations had been seen and before inspecting vector drift or later durations; it is an exploratory gate, not a blinded confirmatory analysis. Proposed native budget/resume tests were retained locally but never built or qualified, and were removed from the product change. No batching algorithm, model default, query instruction, app executable or feature status changes.

## Offline replay and controls

Extract the archive to a new directory, then run these commands from that directory:

```sh
python3 review-index-runtime-profile.py --root full-profile
python3 review-embedding-batch-study.py --root batch-study --corpus full-profile/public-corpus.json
```

The native reader accepts `--app /absolute/path/OSwind.app` for an additional actual-file comparison. Without it, `actualAppFilesReverified` is explicitly false. Neither reader starts a model, service or collector. Original protocols and drivers are retained as historical inputs and must not be executed to replay the checks.

Six existing owned native negative controls reject altered totals, missing requests, changed input/model/corpus declarations and an extra source inserted through the packaged CLI into an independent database copy. Three additional portable batch controls reject altered medians, missing request events and a nonfinite vector even with its updated raw-file hash. Two portable positive controls pass, including archive replay without the installed app. The initial original-reader controls remain separately retained; these checks do not audit the collector's honesty or authenticate a hostile rewritten archive.

The archive includes every original request metadata event, raw batch vector, native SQLite snapshot, public input, process output, protocol, reader and control receipt. All archived files have SHA-256 identities and round-trip verification. Executables, private response headers, duplicate control databases, normal-library data and credentials are omitted.

## Remaining acceptance

This is an indexing diagnostic and an unsuccessful optimization proposal. It does not establish all-day capture, battery life, generated-answer quality, natural desktop relevance or a competitor ranking. The Mac currently reports a locked screen; no capture coverage is claimed. The existing development app remains ad-hoc signed. Full-v0, physical permission/audio, two-Mac/provider and notarized distribution gates remain open.
