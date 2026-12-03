# Selected models across audio, notes, recaps and collectors

Follow-up: [live audio preparation](LIVE-AUDIO-PREPARATION.md) moves CPU/model work off the main actor with fresh admission checks and a newer normal development app. The0629963 qualification below remains historical.

Selecting Ollama now avoids eager Apple text embeddings in live audio, imported audio, app/CLI notes, linked recaps, the app sample library and saved-policy collector imports. This extends the separately qualified [desktop capture policy](SELECTED-MODEL-CAPTURE.md). Default Apple behavior and explicit Apple benchmark fixtures remain supported.

Runtime source: `0629963cd73bea90ad6f28eea570ea8da41c9aef`.

| Path | Selected-model behavior |
| --- | --- |
| Live/imported audio | Shared admission gates Apple preparation on the current search provider; transcript sanitization and secret-triggered clip suppression remain in place |
| App notes and recaps | Freeze eager provider choice at worker launch; existing capture callback indexes with the current selected provider |
| Clipboard and tool results | Saved-settings import preparation selects its embedder, including the learned-privacy path; the app queues selected indexing after admission |
| Sample library | Ollama samples enter the normal background index instead of preparing unused Apple parents |
| CLI notes/audio/recaps | Save the source and finish selected indexing; short sources with an existing Apple parent avoid preparing that parent twice |
| CLI collector batches | Preserve the text/JSON contract; selected Ollama indexing remains an explicit `reindex`, with a pending-index explanation on stderr |

Notes now use the saved CLI privacy policy rather than an unconditional default policy. The paired check uses fictional credential-shaped text to verify both redaction choices. Recap provenance, audio bytes, source payloads and keyword fallback remain independently checked.

## Saved choice and operation boundaries

An audio import now refuses a saved search configuration that disagrees with the app's current configuration before embedding or source admission. Clipboard/tool-result admission checks the same saved search agreement alongside their existing privacy/connection checks. The immutable saved-settings snapshot continues protecting publication if settings change during preparation.

A deliberately started app note/recap worker keeps its initial eager policy; the completion callback uses the current selected search model. Existing library retirement, cancellation, source/media reservations, current-source checks and privacy scans remain part of the tested path. No remote model endpoint is enabled by this change.

Raw library APIs without a saved-settings snapshot retain their explicit embedder contract. Callers supply the model policy; production collector entry points provide a saved snapshot. Explicit Apple benchmark corpus construction remains an Apple baseline.

## Controls and actual local models

The original controls fail nine unused-Apple-load assertions across audio, collectors, notes, recaps, samples and the actual live audio producer. Another control demonstrates that an externally changed saved search choice could publish an audio import under the stale app choice. Original source, logs and engines remain retained. The first fixture also made two incorrect assumptions about audio-error presentation; the corrected check asserts the actual specific refusal status rather than requiring a separate modal/global error.

The authored live-model matrix covers sixteen cases: Apple and Qwen across short notes, long notes, linked recaps, audio imports, live audio processing, clipboard sources, MCP tool results and six-source sample libraries. It runs actual Apple sentence inference and the already installed local Qwen embedding model, validates finite normalized stored vectors/dimensions, long-source passage backlog, exact source/media/provenance and scoped semantic self-retrieval. ASR output and audio hardware are owned substitutes: this does not measure speech recognition or physical recording.

The initial recap query included an intentionally unindexed original, correctly producing a partial-coverage warning. The corrected query scopes itself to Recaps; the warning is preserved in the initial evidence rather than suppressed.

The 44-process frozen before/after CLI comparison, supplemented by two actual unavailable-backend keyword reads, verifies both providers, exact source text, recap linkage, selected model vectors, successful rebuild without changing source payloads/settings, collector pending-index reporting, saved redaction choices and unavailable-backend keyword preservation. Under Ollama the three original unused Apple caches become zero; newly saved recaps have a selected Qwen vector before rebuilding. The first collector invocation omitted required `--stdin`; later reader corrections distinguish payload JSON, legacy Apple BLOBs and deduplicated selected index entities. Those failed collector/reader attempts remain diagnostic evidence.

## Qualification and privacy assets

[Machine-readable results and local development package](../benchmarks/selected-model-ingestion-v1.json) · [468-file raw archive](../benchmarks/selected-model-ingestion-raw-v1.zip) retain original logs, source/input/engine identities, actual vector values and source/retrieval observations. Complete Debug at the frozen runtime source: **3,248 methods; 3,033 passed, 215 explicit skips, zero failures**. Focused Debug, optimized and ThreadSanitizer each have **199 passes, three explicit skips and zero failures**, with zero race reports. Each executes the sixteen-case actual Apple/Qwen matrix: 48 case executions and 96 stored parent-vector row observations total. Eight frozen engine/resource sets (80 files), including original failing controls, remain unchanged.

The three focused skips are existing opt-in real-PII import checks. The pinned native privacy assets are now installed and checksum-verified locally: 201,963,274 catalogue download bytes and a 393,488,824-byte prepared installation under `~/Library/Caches/OSwind/models/pii`. A separate run on the exact frozen final Debug engine passes all three native methods with zero skips/failures. That includes a test retaining the known email miss as a quality limitation. CoreML emits unsupported-shape diagnostics, preserved in the log; requested CoreML policy is not proof of complete GPU/Neural Engine execution. Model installation does not enable learned privacy in a user library.

## Reproduce

Controlled ingestion and lifetime checks require no recording permissions or model download:

```sh
swift test --jobs 2 --filter 'SelectedModelAdmissionTests|SelectedModelLiveAudioTests|SelectedModelIngestionTests'
```

With the Apple sentence model and local Ollama `qwen3-embedding:0.6b` already installed, choose a new output path:

```sh
OSWIND_TEST_SELECTED_INGESTION_OUTPUT=/absolute/new/output \
  swift test --jobs 2 --filter SelectedModelNativeIngestionTests
```

The native collector writes each completed case and a final receipt without replacing existing result files. It stores actual source/index/retrieval observations, including vector values, for independent inspection. Temporary libraries and authored clips are closed and removed after each case. No real clipboard, MCP process, microphone or system-audio device is used.

## Local development package and offline inspection

The current app is `/Users/vibhusapra/Documents/OSwind-builds/2026-12-02-selected-model-ingestion-0629963/OSwind.app`, with `OSwind.zip` and `build-info.json` beside it. All 34 files pass strict ad-hoc signature, own-canonical executable text and ZIP round-trip checks. A further 23 CLI processes against the actual package pass both providers, recap indexing, collector pending-index reporting, saved redaction choices, explicit rebuild and unavailable-backend keyword retrieval. The earlier capture app and every frozen engine remain unchanged. No normal-GUI or notarization acceptance is implied.

Package ZIP: 25,724,842 bytes; SHA-256 `796ad04b92cc2f9debb60650e9deb14b8dd7e57160cfc8ec4aac97ca87639dfa`.

The public archive is 4,259,811 bytes / 468 files, SHA-256 `c34b8a66e5aeb9a66c72531485e77a46ba9e0f21990fba8d0dafb8b55c71bfe7`. A fresh extraction matches every file; the extracted independent reader rechecks log counts, vector dimensions/norms/model identities, source/index contracts and actual CLI outputs. Run `python3 scripts/review-selected-model-ingestion.py /absolute/extracted/root`. Executables, weights and private-key-bearing library databases are excluded. One literal private-key delimiter in the existing joined-frame redaction test is dummy fixture text, not key material.

The updated 24-product/83-requirement report passes desktop/narrow filtering, exact evidence-text, no-overflow and no-runtime-network checks. Seven screenshots are retained; both final expanded evidence views are visually inspected. All feature states remain unchanged.

## Remaining work

The report is scoped to model selection and source/index/lifetime behavior. It establishes no measured speedup, energy/battery budget, physical recording acceptance, speech/answer quality, competitor rank or complete-v0 result. Live audio still performs its admission work synchronously; moving preparation off the UI while preserving fresh privacy checks needs a separate change. Sustained capture/power, wider device/OS acceptance and distribution gates remain open.
