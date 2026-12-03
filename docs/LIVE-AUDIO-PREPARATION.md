# Keep live transcript preparation off the main actor

The later [inactive capture build](CAPTURE-INACTIVITY.md) is the newest local
development delivery; the package below retains this component’s own qualification.

Live audio now runs WAV encoding, transcript sanitization/parent embeddings and
Apple passage indexing in bounded utility workers. The controller remains
responsive while model work is in flight. Retained-file copying and the final
SQL admission stay synchronous on the main actor, immediately after a fresh
privacy check. This is a responsiveness change, not a measured energy saving or
a claim that every audio operation is off the UI thread.

The public synchronous `AudioAdmission.save` API still uses the same preparation
and commit path. Imports, source fields, timestamps, redaction, retained media,
Apple/Qwen selection and saved-settings admission keep their existing contracts.
No capture choice, model, permission or service is automatically enabled.

## Cancellation and privacy boundaries

Only one chunk drains at a time; the existing three-chunk waiting bound remains.
Stop cancels the chunk encoder, parent preparation and passage worker, then the
existing producer drain joins their actual completion. Cancellation cannot
interrupt an arbitrary model call immediately. The private clip and media
reservation remain owned until that call returns, so a vault/library switch
cannot release resources while the worker still uses them.

Before copying or inserting prepared audio, the controller rechecks epoch,
lock, secure input, application identity/exclusion, directory identity, privacy,
retention and selected-search settings. A stale preparation is discarded; a
queued later chunk can use the new settings. Changing an independent answer
provider does not invalidate a prepared transcript.

`finish()` allows queued transcript/passages to complete. `stop()` and
`cancelAndWait()` cancel outstanding work. If cancellation occurs after a source
has committed, that valid source and its retained clip remain; incomplete
passages can require catch-up. The current-epoch capture callback follows the
passage worker, avoiding an automatic catch-up race with the same Apple work.
A canceled old epoch does not publish a late callback/status into a new run.

## Evidence and remaining limits

The new blocking-loader control executes the actual live producer and shared
audio admission with authored PCM/ASR and no hardware. On the original runtime
it fails three assertions: main-thread model work, a premature committed source
and already-finished work. The candidate permits main-actor actions while the
loader is blocked, then verifies exact retained WAV bytes after graceful finish.
Other cases cover canceled drains/media ownership, lock/secure/excluded/changed
identity, privacy cancellation, search/retention drift with the next queued chunk,
and an independent answer-provider change. This demonstrates scheduling and
admission behavior, not a real-world speedup ratio.

The first candidate's source and privacy assertions pass, but six cleanup
assertions incorrectly reject the persistent empty `.staging` directory. The
fixture is corrected to reject retained files and any remaining workspace
contents while allowing that empty parent.

The first actual Apple/Qwen run saves the live source, then its fixture cancels
as soon as a SQL row appears. With indexing now asynchronous, that deliberately
cancels unfinished passages and fails two existing complete-coverage assertions.
The fixture now requests graceful finish and waits for its work before requiring
complete passage coverage. The original canceled run remains failed evidence;
vector, source, clip and retrieval assertions are not removed.

Full Debug passes 3,039 methods with215 explicit skips and zero failures, across
3,254 methods. Focused Debug, optimized and Thread Sanitizer each pass 205 with
three explicit native-PII setup-cache skips and zero failures/race reports.
All 16 authored actual Apple/Qwen ingestion cases run in each focused build:
48 case executions and 96 parent-vector observations. The forty files in four
frozen engine/resource sets and 740 Swift/Package inputs remain unchanged.

Three separate actual CPU/CoreML privacy-import checks pass on the frozen Debug
engine with the installed cache parent. An initial wrong path points inside the
prepared package and safely refuses before inference; that failed attempt is
retained. The known email miss and CoreML shape diagnostics remain limitations,
not full redaction or all-GPU acceptance.

The normal development app verifies all 34 files, its own canonical executable
text, strict ad-hoc signature, three owned CLI probes and all-file ZIP round trip.
The 116-file raw archive passes fresh extraction and the offline reader. Five
altered evidence controls reject; the restored positive passes. Source code,
logs, source/engine hashes and original failures are retained in the
[receipt](../benchmarks/live-audio-preparation-v1.json) and
[raw archive](../benchmarks/live-audio-preparation-raw-v1.zip). Recheck with:

```sh
python3 -m zipfile -e benchmarks/live-audio-preparation-raw-v1.zip NEW_DIRECTORY
python3 scripts/review-live-audio-preparation.py NEW_DIRECTORY
```

Local folder:
`/Users/vibhusapra/Documents/OSwind-builds/2026-12-02-live-audio-preparation-13db138`

App: `OSwind.app`. ZIP: 25,761,537 bytes, SHA256
`b27b6ab2344d9be8b2355df4eb4f61799ce73471d7ab7662a4dc0d376ce1359c`.
Runtime source 13db138; the qualified test head cb7ad13 includes the graceful-finish
fixture update. Earlier 0629963 delivery remains unchanged. New-head hosted
execution is separate from this local qualification.

Authored device/ASR substitutes do not qualify microphone/system-audio
hardware, speech accuracy, normal GUI/TCC, sustained capture, battery/whole-device
power or competitor ranking. Broad feature parity and the existing signed
distribution/two-Mac/24h gates remain open.
