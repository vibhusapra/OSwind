# Desktop capture follows the selected search provider

Snapshots, Accessibility-only text and replay now avoid eager Apple embeddings when Ollama search is selected. Sources still save before the existing selected-model background index runs. Selecting Apple retains its native parent/passages path. This extends the separately qualified [JSON/Limitless import policy](SELECTED-MODEL-IMPORTS.md).

Runtime source: `b9a82ff33acbe0d67576807df5337530b9cb403f`.

| Path | Apple selected | Ollama selected |
| --- | --- | --- |
| Snapshot | Native Apple parent and eligible long-source passages | Save OCR/AX text and permitted JPEG; selected background index follows |
| Accessibility-only | Native Apple parent and eligible long-source passages | Save accessible text without pixels/OCR; selected background index follows |
| Replay | Native Apple parent when a clip commits | Commit the clip without eager Apple work; selected background index follows |

Capture permissions, exclusions, redaction, media admission, observation-span coalescing, cancellation and storage lifetimes retain their existing paths. Model selection does not grant permission to capture or contact a remote endpoint. This change covers the three desktop modes; it does not change every other ingestion path, such as audio.

## Changing providers during capture

A snapshot finishes with the model policy frozen before its OCR worker. Its callback indexes with the current selected provider. A short source with a missing or mismatched Apple parent now queues Apple catch-up as well; previously the callback only queued Ollama or long sources.

Text-only observations retain their exact saved-settings admission guard. A settings change before publication refuses that observation without saving a source. The next observation uses the new saved settings. The live qualification explicitly checks refusal followed by a successful retry; no privacy guard is relaxed.

Replay forwards search-settings changes to the active session. A provider change gracefully closes the admitted clip under its original policy, then the next writer uses the new provider. An unchanged provider retains the active writer. Late frames cannot enter the closed writer. Existing privacy/scope cancellation continues to discard pending clips.

## Qualification

[Machine-readable results and development package](../benchmarks/selected-model-capture-v1.json) · [98-file raw archive](../benchmarks/selected-model-capture-raw-v1.zip) link the complete logs, input hashes, actual engine identities and authored live-model observations. They are scoped software checks, not physical-screen or battery acceptance.

The original snapshot/text controls fail three unused-Apple-work assertions across two methods while source/media checks pass. A separate short-source callback control demonstrates the missing catch-up task. Its first fixture incorrectly expected background vectors inside the immutable source payload; the corrected check reads the actual separate vector index and performs semantic retrieval. Both original logs remain retained.

The authored live matrix exercises actual CaptureController, Vision for snapshot pixels, AppModel capture callbacks, Apple sentence inference, the already installed local Qwen model, automatic indexing and semantic retrieval. Its twelve cases cover both modes, both providers, short/long sources and in-flight provider changes. Source text, keyword reads, model identity/dimensions, media presence, unused-model loads and semantic hits are asserted. The initial live fixture expected text-only settings changes to survive; the existing admission guard correctly refused it. The corrected fixture checks that refusal and the next capture.

Replay tests use actual encoded H.264 clips with the software encoder allowed, in both provider directions. They check pending-source preservation, media presence, closed-writer refusal, unchanged-provider ownership and explicit discard. They exercise the production recorder factory without starting ScreenCaptureKit. Hardware HEVC and physical desktop replay retain their separate qualification gates.

Validation at the frozen runtime source:

- Complete Debug: **3,239 methods; 3,024 passed, 215 explicit skips, zero failures**. Compared with the earlier import qualification, four new opt-in collectors are disabled in ordinary full-suite execution, and one existing wake/visual test skips on its unlocked/thermal prerequisite. The other 210 skip identities are unchanged.
- Focused Debug, optimized and ThreadSanitizer: **108 passed, zero skips/failures each**, zero race reports. The twelve actual native-model cases pass in each build: **36 case executions** total, with identical policy/model identities and dimensions.
- Six actual frozen engine sets (60 executable/resource files), including the failing original controls, remain unchanged across build transitions. Failed controls are evidence of the original behavior, not successful qualification.
- The report retains all 24 products and 83 requirement states. Desktop/narrow filters and exact changed evidence text pass, with no runtime network requests or page errors. Eleven screenshots are retained; three representative evidence views are visually inspected.

The complete Debug suite and focused Debug/optimized/ThreadSanitizer selections are recorded separately. Opt-in live-model checks require installed models and use authored inputs; missing prerequisites fail an opted-in qualification rather than silently replacing a model.

## Reproduce

Run the controlled tests without device access:

```sh
swift test --jobs 2 --filter 'SelectedModelCaptureTests|SelectedModelCaptureModelTests'
```

With Apple sentence embeddings and `qwen3-embedding:0.6b` already installed on the local Ollama endpoint, choose a new output directory whose parent exists:

```sh
OSWIND_TEST_SELECTED_CAPTURE_OUTPUT=/absolute/new/output \
  swift test --jobs 2 --filter SelectedModelNativeCaptureTests
```

The live test creates its output directory and writes each completed case and a final receipt without replacing existing result files, and uses separate temporary libraries. It does not enumerate desktop windows, read Accessibility, record audio, download models or change the user's library/settings. A normal test invocation explicitly skips this optional model matrix.

## Local development app

The current normal package is `/Users/vibhusapra/Documents/OSwind-builds/2026-12-02-selected-model-capture-b9a82ff/OSwind.app`, with `OSwind.zip` and `build-info.json` beside it. All 34 files survive a verified ZIP round trip; its own canonical executable text, strict ad-hoc signature and authored CLI note/search smoke pass. The earlier 97c app and all frozen test engines remain unchanged. This is a development package; normal GUI/device acceptance and notarized distribution are separate gates.

ZIP: 25,724,715 bytes, SHA-256 `897079c0aad136e3265b057def7fbe84b2599259da7eb4941931f1756edb8f96`.

The 1,085,820-byte public archive has 98 files, SHA-256 `88e593d97af23ea380f4e4e1a804871f26aec82d3a6d9ba7765f5960d830f210`. Fresh extraction matches every file, and the extracted portable reader independently rechecks all log counts and 36 authored observation contracts. Native executables, model weights and captured desktop libraries are excluded; engine identities are retained as manifests. Run `python3 scripts/review-selected-model-capture.py /absolute/extracted/root` from the extracted archive.

## Remaining gates

The follow-up ingestion audit still finds eager Apple work in live audio admission, imported audio, app/CLI notes and some sample/recap callers. Those paths need their own model-policy and lifecycle qualification. Explicit Apple benchmark baselines should retain their declared comparison model.

There is no measured speedup percentage, energy budget, 24-hour natural-workload pass, broad older-macOS/device acceptance, notarization or product-rank claim here. Full-v0 feature states remain unchanged. The current feature ledger and outstanding physical capture, power and distribution work remain authoritative.

The subsequent [ingestion policy qualification](SELECTED-MODEL-INGESTION.md) addresses the listed audio, notes, recap and collector follow-ups at runtime `0629963`. Its evidence is separate from this earlier capture package.
