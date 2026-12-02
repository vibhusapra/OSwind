# Recommended local search, backed by a profile comparison

Settings → Models now starts with **Recommended local search**. Check the search server, optionally start the installed local runtime or download `qwen3-embedding:0.6b`, then choose **Use model and build index**. Download/start remain explicit actions. The selection preserves your existing search endpoint and other settings, verifies that the private settings file saved successfully, and uses the existing cancellable index worker. Capture and keyword search do not require this download. Existing saved choices and the Apple provider default remain unchanged.

[Interactive comparison of all 300 queries](qwen-retrieval-review.html) · [Complete metrics and qualification](../benchmarks/qwen-retrieval-profile-v1.json) · [Original Apple study](EXTERNAL-RETRIEVAL.md)

| Existing native profile | nDCG@10 | Recall@10 | Recall@100 |
|---|---:|---:|---:|
| Keyword, both runs | 0.679830 | 0.793278 | 0.882556 |
| Apple hybrid | 0.345740 | 0.628167 | 0.871889 |
| Apple semantic | 0.043019 | 0.068333 | 0.250667 |
| Qwen hybrid | 0.706958 | 0.828222 | 0.943333 |
| Qwen semantic | 0.684960 | 0.830444 | 0.943333 |

All 300 published SciFact queries remain in each macro denominator. Qwen hybrid improves on keyword nDCG@10 on 72 queries, regresses on 48 and ties on 180. No significance claim is made. All 300 keyword orders match between runs. These relevance metrics do not measure generated-answer correctness, desktop generalization or competitor standing.

## Exact execution

Both studies use the unchanged qualified b239710 native app, CLI SHA-256 `ea643453d1850ebc60038e5fa5c03db4af97062716052d4d4f34e4152c6516b1`. Native backup/restore seeds an independent Qwen library with all 5,183 original titles/abstracts, empty app fields and fixed dates. Labels stay outside the index. The explicit isolated public-corpus redaction exception from the Apple study remains in that test library only. No capture, answer generation, provider payment or app rebuild occurs during the study.

The existing Ollama profile uses the existing desktop instruction, minimum similarity 0.25, model-versioned source/passage vectors and its existing fusion path. All 900 Qwen query attempts complete with zero process failures, zero warnings and no fallback. All 600 hybrid/semantic replies identify:

`ollama:qwen3-embedding:0.6b@ac6da0dfba84a81fdbfbaf330198c33cd77c4cdfc53e8bc50eb581914a15621d:desktop-v1:d1024`

The server reports Ollama 0.40.8, Qwen3 GGUF Q8_0, 595.78M parameters and 1,024 embedding dimensions. Three actual local blobs total **639,151,388 verified bytes**, unchanged before/after indexing and queries. The API digest matches a verified nested upstream manifest inside a local wrapper; the wrapper hash itself differs. An initial rejected probe inferred a nonexistent root from `parent_model`; the corrected proof uses the API's actual `modelfile FROM` blob and nested manifest. Both observations remain retained. No model weights are included in Git.

During indexing, the runtime reports 2,974,558,453 bytes resident in GPU memory. This establishes reported residency, not that every operation ran on the GPU. Preparation/query wall times are retained as functional observations; background load and caches were not controlled for a latency, throughput or energy comparison.

## Checking the evidence

The independent reader imports no candidate runner/scorer. It checks all raw arguments/questions/replies and model identities, all 5,183 native originals, 89,887 returned source bodies, and independently recomputes every per-query and macro score. Six altered receipts are rejected: changed aggregate, missing attempt, changed source body, changed model ID, changed executed question and changed after-model digest. Original and restored copies pass. The initial control collector finished its eight checks and then failed a post-check because a list shadowed Python's `all`; the recovery collector verifies every original response hash and runs the original read-only review again. No inference was repeated to replace a result.

The [42,807,864-byte raw archive](../benchmarks/qwen-retrieval-profile-raw-v1.tar.xz) has SHA-256 `de4813981e708257dc7771e560b766b7c43c38d67b7f88714d98a4468cd48d70`. All 2,797 archived files were reopened and hash-checked after packaging. It contains original corpus/labels, all responses, native public SQLite, model/weight observations, protocol/runner/reviewer sources, failed probes and negative controls. Executables, weights, duplicate seed/backup databases, control-copy overlays and transient sidecars are omitted. Raw paths retain the original absolute execution destinations for provenance.

The original locally executed reader remains in the archive. The portable archive reader accepts the extracted Qwen and Apple raw trees and does not require the original executable to exist. It verifies archived data, not current model files or executables; the contemporaneous local receipts establish those checks.

```sh
python3 scripts/review-qwen-retrieval-archive.py QWEN_EXTRACTED_DIR APPLE_EXTRACTED_DIR
```

## Product validation and remaining work

The setup controls reject remote/non-embedding/unidentified models, stale endpoint lists, overlapping index work, retired libraries and refused settings saves. A live native check uses the real local server and actual AppModel action on twelve authored notes; discovery, explicit saved selection, complete indexing and unchanged source text are checked. This test starts no server, downloads no model and captures no desktop/audio. Component renders cover discovered/not-discovered states at 760/540 widths in light/dark appearances. These are controller/raster checks, not a physical mouse/keyboard acceptance test.

Debug completes **48 passed, zero skipped/failed**, including the explicitly enabled live and raster checks. The frozen optimized and TSan engines each complete **46 passed, two opt-in skips, zero failed**, with zero sanitizer race reports. Original post-test collector failures and two refused direct sanitizer launches remain retained; the accepted process receipts come from the complete frozen engines without rebuilding. [Full setup qualification](../benchmarks/qwen-search-setup-v1.json) · [87-file raw setup archive](../benchmarks/qwen-search-setup-raw-v1.zip).

The normal release package is strictly ad-hoc signed, passes an authored-note CLI search and verifies all 34 app files through the ZIP round trip. Its executable text matches its own canonical build products, but differs from the earlier optimized test executable; the initial stronger equality guard refused and is retained. It is not notarized and no same-executable test claim is made. A mouse-driven attempt observed the normal package with the three authored notes and opened Settings, then the original scoped session was lost before selecting Models. Further setup mutations stopped; the owned notes and Apple selection remain unchanged and the app is closed. This does not complete physical setup acceptance or establish normal-library invariance.

A [subsequent native follow-up](../benchmarks/qwen-search-setup-native-v2.json) keeps the owned launcher alive and completes the actual normal-package path: Settings → Models → Check search server → Use model and build index. The UI shows preparation, progress/cancel, the selected Ollama provider, then **Search index ready · 3 memories**. After a normal Quit, independent SQLite/settings reads verify all three Qwen vectors, unchanged authored notes and only the intended provider change. A reopened packaged CLI semantic query returns all three notes with the exact Qwen identity and no warnings. All 34 package files remain unchanged. This accepts one authored native setup path on this actual package; the first lost-session attempt remains retained, and broader physical device/privacy/audio/capture acceptance stays open. [Complete follow-up receipt](../benchmarks/qwen-search-setup-native-raw-v2.zip).

This study supports a clearer optional local-search path. It does not justify changing every user's provider, claim full feature parity or establish a top-three product. Wider independently labeled desktop/multilingual corpora, held-out answer quality, controlled latency/energy, 24-hour unlocked capture, physical audio/permission acceptance, two-Mac sync and signed distribution remain open.
