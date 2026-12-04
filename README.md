# OSwind

Local desktop memory for your Mac: save chosen windows and conversations, search retained evidence, and ask questions with links back to the original source. Open source, with local models and optional bring-your-own API keys.

**v0 is in development.** Capture, retrieval, local audio, saved answers, recaps and privacy controls are implemented to varying levels of validation. The [83-requirement matrix](docs/desktop-memory-landscape-2026-12-02.html) compares 24 offerings with explicit source dates and records every gap. Complete personal-device sync, sustained power measurements, notarized distribution and broad live device acceptance remain open. Whole-product parity and a top-three ranking are not established.

- [Build and run](#build--run) · [Local models](#local-models) · [Command line](#command-line)
- [Feature scope and progress](docs/PROGRESS.md) · [Current competitive research](docs/desktop-memory-landscape-2026-12-02.html) · [Benchmark receipts](benchmarks/README.md)
- [Selected-model desktop capture](docs/SELECTED-MODEL-CAPTURE.md): snapshot/text/replay model policy and source-preserving handoffs.
- [Selected-model ingestion](docs/SELECTED-MODEL-INGESTION.md): audio, notes, recaps and collectors with actual local-model and package checks.
- [Process resource observations](docs/PROCESS-RESOURCE-OBSERVATION.md): public CPU counters, explicit sleep gaps and the open sustained-performance gate.
- [Live audio responsiveness](docs/LIVE-AUDIO-PREPARATION.md): off-main source preparation, current local development app and validated cancellation/privacy boundaries.
- [Inactive desktop capture](docs/CAPTURE-INACTIVITY.md): default pause or explicit slower checks for passive reading/viewing, with lock and privacy guards.
- [Snapshot recall](docs/SNAPSHOT-DUPLICATES.md): small edits and changed context survive bounded duplicate checks; development-signed app for that revision and measured function costs.
- [Window revisits](docs/SNAPSHOT-REVISITS.md): returning to unchanged content preserves a new timestamped point while sharing validated images and compatible search indexes.
- [Capture privacy](docs/CAPTURE-PRIVACY.md) · [Component qualification history](docs/COMPONENT-QUALIFICATIONS.md)

The native [two-Mac sync preview](docs/SYNC-PUBLIC-LIFECYCLE-WIP.md), in Settings → Connect, pairs trusted devices and explicitly connects a signed shared folder for encrypted memory transfer. Setup does not change capture choices. Saved-folder reconnect is manual by default; a later [opt-in reconnect and durable pause branch](docs/SYNC-RECONNECT-INTENT-WIP.md) is under separate development. Complete membership refresh, revocation and rotation remain unfinished. Enrolled local/approved-peer erasure joins app producers and opens a quiet fresh workspace, with restricted recovery for unfinished cleanup. Local group erasure waits for exact review before publication and does not purge provider archives or backups. The [public/app component is separately qualified](benchmarks/sync-public-lifecycle-v1.json) at `8b1cdc2`: 2,484 full Debug passes, 932 expanded sanitizer/optimized passes each and 280 owned Keychain/APFS/render passes. This is component evidence; complete sync and external acceptance remain open.

The [membership development preview](docs/SYNC-PEER-MEMBERSHIP-WIP.md) adds reviewed peer catch-up, original-close recovery and opt-in enlarged-group reconnection. Its 31 selected native Debug cases pass; broader qualification and full sync remain unfinished. Default setup remains two-Mac, and the parent qualification retains two failed methods.

Separately qualified internal components: [pairing](docs/SYNC-PAIRING-PREVIEW.md), [checkpoint delivery](docs/SYNC-DELIVERY-CHECKPOINTS-WIP.md), [native writer admission and recovery export](docs/SYNC-NATIVE-ADMISSION-WIP.md), and [native35 erase/worker joins](docs/SYNC-ERASE-AUTHORITY-WIP.md). Source `8d5bc1d` passes 2,464 full Debug tests, 895 affected sanitizer/optimized tests each and 237 owned Keychain/APFS tests. These receipts do not qualify subsequent public/app runtime changes. Physical two-Mac/provider, signed GUI/TCC, sustained power, notarized distribution and whole-product parity/ranking remain unverified.

![Rendered OSwind sample workspace](assets/workspace-sample.png)

*Native sample workspace rendered for layout review; these are synthetic memories.*

## Build & run

macOS 14+, Apple Silicon recommended, Swift 6.2+ / Xcode 26+ to build. Building the Apple Intelligence integration requires an SDK with FoundationModels (Xcode 26+); it runs only on macOS 26+ with Apple Intelligence enabled. SwiftPM resolves pinned USearch/NumKong search, FluidAudio speech and Hugging Face tokenizer dependencies; third-party notices are bundled.

```bash
swift test
scripts/build-app.sh release
open dist/OSwind.app
```

For an isolated sample workspace: `open dist/OSwind.app --args --demo`. Demo records are labeled sample data; the default demo library is separate. `OSWIND_DATA_DIR` takes priority, so use a fresh explicit directory when testing with that variable.

To install locally, copy `dist/OSwind.app` to `/Applications`. The build is ad-hoc signed, not Developer ID notarized. Permission grants attach to the app's identity and location; rebuilds may require granting access again.

## What v0 contains

- [Limitless API text import](docs/LIMITLESS-IMPORT.md): saved response files become searchable notes with original time ranges, Markdown, nested speaker text and stable retry IDs. Account-export ZIPs, Rewind databases/video, chats and audio migration remain future work.

- [Review and insert drafts](docs/CONTEXTUAL-DRAFTS.md): edit an evidence-backed answer, then explicitly insert into a shortcut-selected native text field or Copy. Protected/changed fields and uncertain writes are guarded; browser/terminal/IDE insertion and live signed-app acceptance remain open.

- [People & projects](docs/ENTITY-MEMORY.md): on-device suggestions and explicit project aliases, source-linked curation/merges, scoped search/Ask and read-only integrations. Full backup preserves this layer; source JSON/Markdown currently do not.

- [Text-only Accessibility mode](docs/ACCESSIBILITY-TEXT-CAPTURE.md) reads permitted focused-window text without Screen Recording, pixels or OCR; explicit saved scope, privacy checks and repeated-text suppression apply. Some applications expose incomplete or no accessible text.
- ScreenCaptureKit focused-window snapshots or opt-in hardware HEVC replay with timed OCR/Accessibility text; native frame seeking and OCR boxes. Multi-display capture uses masked snapshots; see [replay scope and checks](docs/REPLAY.md).
- [Display selection and crop regions](docs/CAPTURE-REGIONS.md) preserve chosen display identities, crop window/display snapshots before OCR, and refuse wider replay fallbacks. Native crop alignment and hardware acceptance remain open.
- [Bounded accessibility reads](docs/ACCESSIBILITY-CAPTURE.md) keep snapshot/replay/audio tree traversal off the UI thread; cancellation and fail-closed work budgets preserve capture boundaries. Shared-read cancellation and audio epoch/session guards are tested; physical availability/energy measurements remain open.
- [Source-linked saved recaps](docs/RECAPS.md), with original evidence anchors, revision checks, transitive erasure and privacy-aware JSON/Markdown portability.
- [Frozen natural-speech evaluation](docs/HELDOUT-EVALUATION.md): public plans, independent DER/WER scorers and model-free CI contracts. Both frozen test runs are complete with retained failures and regressions; this is not a competitor ranking.
- [Local visual memory search](docs/VISUAL-SEARCH.md): screenshots and all declared replay frames, protected matched previews/time seek, scoped queries, resumable background indexing, complete-frame backup/restore and CLI/HTTP/MCP. Optional pinned SigLIP2 models, one-click local preparation and manual bundle selection; no image cloud fallback.
- [Native PII setup](docs/NATIVE-PII-SETUP.md) in Models settings or CLI, with progress/cancel, pinned local assets and CPU/Core ML checks. [Explicit inspection](docs/NATIVE-PII-RUNTIME.md) uses whole-grapheme masks and a drainable owner. Experimental; production capture/egress and privacy-quality acceptance remain open.
- [Encrypted libraries](docs/VAULT.md): managed AES-256 APFS images, passphrase/optional user-presence Keychain, native setup and lock screens, verified source-preserving copy, closed-handle refusal and volume-detach truthfulness. Real authentication and native acceptance remain open.
- [Full-library erasure and recovery](docs/WIPE.md), including orphan media, coordinated file writers, background progress, durable retry and explicit compaction outcomes.
- [Selective history erasure](docs/HISTORY-ERASURE.md) by time, app, bundle ID and website, with preview guards and retryable retained-media cleanup. [Individual deletion and retention](docs/DELETION.md) also preserve shared files and report partial cleanup.
- Light / Balanced / Detailed capture profiles, perceptual duplicate suppression, default inactivity pause or explicit slower checks, sleep/lock suspension and thermal/low-power backoff.
- SQLite WAL + FTS5 keyword search, Apple sentence embeddings or optional local GPU Qwen3 embeddings, model-versioned indexes, optional HNSW retrieval with live source validation and hybrid ranking.
- [Activity calendar](docs/ACTIVITY-CALENDAR.md), with complete daily/hourly counts, exact repeated-hour search scopes and cancellable background refresh.
- Native timeline, app/date filters, saved memories, notes/tags, query-matched excerpts/highlights, OCR region inspection, source URLs, capture health and storage insights.
- [Required phrases and Boolean content search](docs/SEARCH-EXPRESSIONS.md) across keyword, semantic, hybrid and Ask, with literal escape and scope-safe follow-ups.
- Durable local Ask conversations, follow-up subject context, per-turn evidence cards/scope, cancellation, chat deletion and Markdown export. Deleting or revising a source removes chat answers that cited it.
- Evidence-only answers without downloads; on-device Apple Intelligence; local Ollama; optional OpenAI-compatible and Anthropic BYOK. Keys live in Keychain. Cloud context is opt-in.
- Optional microphone and system-audio capture with [bounded per-source PCM ingress](docs/AUDIO-INGRESS.md), format/interruption refusal, dropped-duration warnings and 30-second chunks, Whisper.cpp or resident Parakeet v3 Core ML transcription, ANE/GPU/CPU policies, timed transcripts, separate source labels and a silence gate. Raw clip retention is opt-in.
- App/domain/window exclusions, common-secret pattern redaction with raw-image suppression, retention and storage pruning, deletion, JSON export/import.
- [Whole-library Markdown / Obsidian export](docs/EXPORT.md): complete timed sources, source-linked conversations, optional retained media, current privacy rules, progress and cancellation.
- Menu bar controls, global search shortcut ⇧⌘Space, pause ⇧⌘P, login item support, setup and permissions UI.
- Read-only, token-authenticated localhost API; MCP stdio server for trusted local assistants.

These are implementation claims. The progress ledger separates automated tests, live verification and outstanding validation. [View the native chat sample](assets/chat-sample.png) or [highlighted search sample](assets/search-excerpt-sample.png).

## Local models

```bash
scripts/setup-models.sh
```

Installs Ollama and whisper.cpp through Homebrew if missing, starts a loopback Ollama server if necessary, pulls `qwen3.5:4b` and `qwen3-embedding:0.6b`, and checksum-verifies Whisper `base.en` from its publisher's Hugging Face repository. Setup pins Ollama serve/pull calls to `127.0.0.1:11434`, including when an ambient `OLLAMA_HOST` names a remote server. Model weights remain outside this Git repository. For native Parakeet, choose it in Settings → Audio and use **Download and use**. The app downloads/verifies models with progress and cancellation; no source checkout or Python is needed. `oswindctl native-model install parakeet` is the CLI alternative. The pinned 483 MB download checks every SHA-256 and never replaces an existing install. Optional imported speaker labels have their own **Download and use** control (22 MB); macOS 15+ is required for this stage. See [native speech setup and limits](docs/AUDIO.md). Whisper defaults to `~/Library/Caches/OSwind/models/ggml-base.en.bin`. Settings → Models offers independent answer/search models, installed-model discovery, download progress/cancel, runtime GPU residency and resumable search indexing. The app can start an installed Ollama server with cloud inference disabled; it never replaces an existing server. Large downloads are optional for capture and keyword search.

The compact local chat preset is [Qwen3.5 4B](https://ollama.com/library/qwen3.5:4b); the larger [Gemma4 E4B](https://ollama.com/library/gemma4:e4b) preset is available in Models. `OSWIND_CHAT_MODEL=gemma4:e4b scripts/setup-models.sh` selects the larger setup download. Resolved formats and footprints depend on the runtime/platform. Our [unchanged-engine comparison](docs/LOCAL-MODEL-COMPARISON.md) retains improvements, remaining citation errors, an Apple refusal and first-request startup delays. Existing saved model choices remain unchanged. Generation that reaches a provider's output limit fails without saving a partial chat answer.

Settings → Models → Answer engine offers [Load selected answer model](docs/LOCAL-ANSWER-PREPARATION.md) for an installed Ollama model. It sends an empty request with finite retention, checks model identity and reported memory, and shows an expiring observation with cancellation. Saved selections stay unchanged; first answers may still need initialization.

The [local model library](docs/MODEL-LIBRARY-ROUTING.md) has explicit Answer server and Search server destinations. Discovery, installed-model choices, startup and downloads use the selected endpoint; download progress keeps its original destination visible when settings change. Cancelling a request remains busy until its task exits.

Settings → Models → **Recommended local search** now offers server discovery, explicit model download and **Use model and build index**. The [complete Apple/Qwen comparison](docs/qwen-retrieval-review.html) covers all 300 SciFact test queries: Qwen hybrid nDCG@10 is 0.706958, versus keyword 0.679830 and Apple hybrid 0.345740. It retains regressions and raw evidence; these are scientific retrieval metrics, not desktop answer accuracy or a product ranking. [Setup and limitations](docs/QWEN-SEARCH-SETUP.md). A [second complete technical-question comparison](docs/technical-retrieval-review.html) confirms the existing Qwen profile on all506 queries/17,405 originals, while retaining all30 regressions against keywords. Existing saved choices and the Apple default remain unchanged. [JSON and Limitless imports now follow the saved search model](docs/SELECTED-MODEL-IMPORTS.md), so an Ollama selection avoids preparing an unused Apple cache before its separate index builds. The [external OpenRecall component comparison](docs/openrecall-retrieval-review.html) adds a complete MiniLM run, every query regression and the separate standard-install/search-route failures. It supports a component comparison, with full-product and power qualification still open. The [multilingual OCR review](docs/multilingual-ocr-review.html) covers all 30 observed native language identifiers and retains unsupported-script and mixed-page-order failures, with actual images and Unicode ground truth.

Apple's default sentence embeddings are English. For multilingual text, select Ollama embeddings in Models and build the additional index. Search strategy defaults to Automatic: unfiltered archives with at least 20,000 selected-model vectors use a background-built HNSW cache, while smaller and filtered searches stay exact. Exact remains available for exhaustive results. Indexed explicitly opts into approximate candidate selection with float32 reranking; it can miss neighbors. Cancel pauses graph preparation until explicitly resumed; completed embedding batches remain durable. Cancelled partial graph construction currently restarts.

Hybrid search warns when falling back to keywords or when vectors cover only part of the range. Semantic-only reports model failure explicitly. Vision OCR auto-detects supported languages. Choose a multilingual Whisper model and language for non-English speech. No unmeasured GPU speedups are promised: the runtime's `ollama ps` and whisper.cpp backend logs establish actual model execution.

## Command line

The executable is `oswindctl` (a distinct name avoids case-insensitive filesystem collisions with `OSwind.app`).

```bash
swift run oswindctl doctor
swift run oswindctl note "Maya owns Friday's release checklist"
swift run oswindctl search --mode hybrid "release checklist"
swift run oswindctl ask --provider apple "Who owns the checklist?"
swift run oswindctl chat new
swift run oswindctl chat ask CONVERSATION_ID "Who owns the checklist?"
swift run oswindctl chat export CONVERSATION_ID conversation.md
swift run oswindctl models list
swift run oswindctl reindex --model qwen3-embedding:0.6b --use-model
swift run oswindctl index-search --model qwen3-embedding:0.6b --use-index
swift run oswindctl eval-retrieval --model qwen3-embedding:0.6b
swift run oswindctl benchmark --count 1000
swift run oswindctl benchmark-vectors --count 100000 --indexed --quality-queries 16
swift run oswindctl activity --month 2024-11 --day 2024-11-03 --time-zone America/New_York
swift run oswindctl help
```

Pass `--data /absolute/directory` or `OSWIND_DATA_DIR` for an isolated store. Normal data lives in `~/Library/Application Support/OSwind`. Never commit a real activity database, screenshots, exported memories, or credentials.

For an unlocked Mac with capture permission, `python3 scripts/live-capture-smoke.py` checks real targeted capture/OCR, exclusions, secret redaction, image suppression and deletion using disposable synthetic apps and a temporary store.

The [persistent soak controller](docs/SOAK-CONTROLLER-RECOVERY.md) now joins its owned processes even when diagnostics cannot be written. The original requested 24-hour trial stopped incomplete during disk exhaustion; its partial results and failure are retained. A new sustained capture/power result remains pending.

## Backup and restore

Settings → Data creates a full `.oswindbackup` package and restores a separate verified library. Retained media, chats, metadata and vectors travel together; credentials, API tokens, models and disposable caches are excluded. Restored services and automatic cleanup start off. Packages are plaintext. See [backup usage and limits](docs/BACKUP.md).

## Integrations

See [API & MCP](docs/INTEGRATIONS.md). Enabling MCP gives its client access to your local memory. That client may send results to its own provider. OSwind does not control another assistant's data policy.

## Privacy boundaries

Capture begins when you resume it. Audio sources start independently; Pause stops both screen and audio. Explicit Stop audio finishes a short final segment; privacy pauses discard pending chunks. Default capture is the focused window. Browser capture fails closed when domain rules need a URL and Accessibility cannot provide one. Full-display mode masks all browser apps because background-tab URLs cannot be verified. Window-title detection of private browsing is best effort and varies by browser and language.

Secret redaction is pattern-based, not a guarantee of complete PII removal. Optional native PII models can be prepared in Settings for explicit local inspection; learned results are not applied to automatic recording or export. [Native hybrid checks on 72 authored sources](docs/NATIVE-PII-QUALITY.md) and [918 inspections on 153 external synthetic documents](docs/PII-DOMAIN-VALIDATION.md) retain separate scopes. On the broader set, combined 0.7 coverage is 118/250 values with 4/45 policy-negatives flagged on CPU, and 115/250 with 3/45 on Core ML. No production privacy operating point is accepted. [Earlier learned evaluation](docs/PII-EVALUATION.md) retains model-only results and integration blockers. Detected production-pattern secrets suppress screenshot retention as well as redacting text. Audio privacy is separate: a one-second foreground privacy check stops audio on an exclusion, and context is renewed before WAV creation and after transcription before admission; raw chunks exist during local processing, with optional retained playback clips. Detected secrets suppress retained audio. Changes within a polling interval remain a limitation. Live capture uses microphone/system track labels. Imported recordings optionally receive recording-local speaker labels and manual names, with indexed name search, `speaker:"Maya"` scopes and speaker-tagged answer evidence. Labels do not identify people across recordings. See [audio imports and playback](docs/AUDIO.md).

Chat follow-ups use recent user questions to resolve the subject and retrieve fresh evidence within the current scope. Generation receives the current question and the freshly read source excerpts. Earlier questions are kept out of the answer prompt to reduce repeated-question errors. Earlier generated conversation prose is not automatically reused as evidence. Explicitly saved recaps are searchable, labelled AI-generated, linked to their originals and accompanied by a save-date warning. Long sources use query-anchored lexical excerpts (or opening/ending passages for recaps), with omission markers and access to the complete source. Long source bodies also have overlapping semantic passages with validated source anchors; lexical excerpts remain the fallback. Chat source text is hydrated from the live store, rather than copied into a second source archive. Deleting/revising a source removes citing turns and resets their session titles; retention also ages out chat turns. New saved recaps retain source dependencies: revising or deleting an original removes their live derived chain. Legacy recaps without links, explicit independent notes, copied text and exported files remain independent copies. Apple generated claims use guided source-number output; valid citation numbers do not prove factual support.

SQLite and images are local with restrictive directory permissions. Source includes an optional [encrypted-library package](docs/VAULT.md) with passphrase and user-presence Keychain support; ordinary libraries remain plaintext. The currently installed schema17 build does not include this feature. Real authentication and release acceptance are still open. Use FileVault for the rest of the disk. Ordinary deletion cannot guarantee forensic erasure from APFS snapshots, backups or exports. No analytics, advertising, account, vendor telemetry or automatic cloud fallback is included.

## Development

Original implementation, MIT licensed. Competitor repositories informed research; no competitor source has been vendored. Contributions should add meaningful tests, update the feature ledger, preserve privacy boundaries and avoid unsupported parity/performance claims. See [architecture](docs/ARCHITECTURE.md).


### Search a specific moment

Query filters apply to when a memory was captured. The UI shows removable chips and the actual time bounds; selected controls apply together with query filters.

```bash
oswindctl search --details 'release decisions yesterday app:"Safari"'
oswindctl search --mode keyword 'tag:work is:favorite on:2026-10-22'
oswindctl search 'kind:audio since:2026-10-22T07:00:00Z until:2026-10-23T07:00:00Z'
oswindctl search --literal 'yesterday app:Safari'
```

Examples assume `oswindctl` is on PATH; repository builds use `.build/release/oswindctl`. Supported English ranges include today/yesterday, this/last week or month, this/last weekday, this morning/afternoon/evening, last night, and past/last numeric hours/days/weeks/months. Weeks start Monday; plain dates use the Mac's local time zone. `since:` includes its boundary and `until:` excludes it. Quote multiword values (`app:"Google Chrome"`); quote whole date/operator phrases or use literal mode to search them as content. Unknown ordinary colon words remain text; malformed recognized filters fail visibly. This is a bounded grammar, not general temporal reasoning about due dates or every language.

CLI `--details` includes the resolved filter; ordinary search preserves its result-array output and prints applied-scope diagnostics to stderr. HTTP/MCP accept `literal: true` to disable query interpretation while keeping explicit filter parameters. HTTP query parameters use form encoding: spaces may be `+` or `%20`, while literal plus signs must be `%2B`. Use a query encoder, for example:

```bash
curl --get 'http://127.0.0.1:47831/v1/search'   --data-urlencode 'query=C++ yesterday app:"Xcode"'   --data-urlencode 'mode=keyword'   -H "Authorization: Bearer $OSWIND_TOKEN"
```

Saved chat turns retain their actual absolute scope and time zone. Follow-up subjects can use earlier user questions; the current controls/question determine the current scope. Broader date grammar and native interaction verification remain in [the progress ledger](docs/PROGRESS.md).

![Query filters in the minimum-size search layout](assets/query-scope-search.png)

![Scoped Ask at the minimum window height](assets/query-scope-ask.png)

[Required content expressions](docs/KEYWORD-EMPTY-CONSTRAINTS.md) now reject globally absent operands before candidate ranking. Content and speaker indexes are checked in the same snapshot; complete row filters and relevance order remain in force. Fresh authored paired CLI results and retained limits are documented.

[Durable enrolled-owner response recovery](docs/SYNC-DELIVERED-RESPONSE-WIP.md) now preserves the exact encrypted joining response through internal membership handover and process death. Public owner addition stays disabled until the app session/drain/close/reopen lifecycle is integrated; complete sync remains open.

Saved opt-in reconnect/pause and keyword startup now have [source-bound local qualification](docs/KEYWORD-STARTUP-WIP.md). The [authored three-binary CLI comparison](docs/OFFLINE-KEYWORD-COMPARISON.md) retains improvements and the slower broad-query case with raw evidence. Complete sync, sustained physical energy and signed distribution remain unfinished.
