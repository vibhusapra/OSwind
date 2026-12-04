# Keep observed window returns in history

An unchanged window is still a new observation when you return to it. Automatic
A → B → A capture now retains three timestamped points. Within one uninterrupted
visit, identical frames still skip OCR and new source rows. These are sampled
points, not continuous attention or inferred durations.

The revisit path shares the already retained JPEG after checking the source
revision, record fields, library identity, file stamp and exact JPEG digest. It
copies compatible parent vectors and complete passage indexes through the normal
revision-checked admission APIs, without loading a model. Missing, revised or
tampered evidence takes the fresh recognition path. Curated favorites, tags and
other evidence links do not transfer to a new observation.

Index reuse is bounded to 32 models, 8 MiB of vector payload and 256 passages per
model. Invalid, missing or larger indexes remain available for the selected
provider's normal catch-up. The 64-entry cache stores digests and source identities,
not pixels or text. This adds no schema migration or inferred observation spans.

A privacy, permission, lock, idle refusal, pause or settings boundary interrupts
the visit. A deliberate slower-cadence budget skip preserves it. App activation
interrupts continuity even when its immediate capture request is throttled.
All frames in a stable multi-display batch share one visit token.
Unobserved same-app window switches between samples cannot establish a visit.

A shared media reservation spans reuse validation through admission. The image
remains while any observation refers to it; deleting its last source permits
normal cleanup. Failure to save a new visit never removes an existing image.
A fresh library/file/context check remains immediately before synchronous SQL
admission, including when image retention is disabled. Cancellation waits for
actual owned work to return.

## Qualification

Runtime and qualified source: `a6ceaa8`.

- Full Debug: **3,097 passed / 220 explicit skips / zero failures**.
- Focused Debug, optimized and Thread Sanitizer: **240 passed / eight explicit
  native opt-in skips** each, zero failures or race reports.
- Twenty dedicated revisit methods pass in each focused build. Six actual
  Apple/Qwen provider executions verify 512-D/1024-D parent vectors, complete
  long-source passage indexes and retrieval scoped to the newly observed point.
- Four frozen engine sets, 749 Swift/Package inputs and the committed 11-pin
  dependency lock verify unchanged. The normal app is built separately.

The eight focused skips remain six native browser/device proofs, one targeted
capture soak and one encrypted-volume snapshot case. No normal desktop or
physical-device acceptance is inferred from authored frames.

The unchanged prior runtime (`ccffd07`, runtime `11d1d30`) executed the same final
20-method revisit corpus: **17 failed / 3 passed**. All tracked production source
files matched that commit during the comparison; the candidate files were restored
and checked afterward. Some failing methods require the new revisit branch to
reach their admission hooks; these are not 17 independent historical defects.
The candidate passes all 20 methods in each focused build. Initial compilation,
native-vector-table and premature fixture-hook mistakes remain in the raw history;
the final fixture checks both supported parent-vector storage paths and targets
the actual post-preparation admission phase.

The authored 64×64 workload retains **100 point observations, 100 indexed parents,
two JPEGs and two OCR calls**, then skips 100 unchanged checks. Per-call timing
covers injected frames, synthetic 2-D vectors and the actual capture/store path;
it excludes desktop acquisition and model inference. It is not a sustained CPU,
GPU, battery, peak-memory or competitor-speed measurement.

Capture-call observations below are **median / p95**, in milliseconds. The visit
column contains 98 returns after two initial observations; stable contains 100
unchanged checks. These are the small injected workload above, not desktop FPS.

| Build | Return with shared assets/indexes | Stable skip |
| --- | --- | --- |
| Debug | 2.41 / 2.65 | 0.44 / 0.47 |
| Optimized | 2.26 / 2.52 | 0.39 / 0.42 |
| Thread Sanitizer | 5.54 / 5.78 | 0.75 / 0.80 |

## Local development app

[Open the build folder](/Users/vibhusapra/Documents/OSwind-builds/2026-12-05-snapshot-revisits-a6ceaa8) contains `OSwind.app`,
`OSwind.zip` and `build-info.json`.

The separately built normal release package uses the available **Apple Development**
identity. Its default requirement matches the previous development delivery across
changed runtime code. All 34 app files, its own canonical executable text,
strict signatures, three isolated CLI checks and the full ZIP round trip verify.
No app installation/launch, TCC changes, private-key export or notarization occurs.
This does not establish normal GUI behavior or permission persistence.

ZIP: **25,895,503 bytes**, SHA-256
`6e220be74c9ae4dacd4a061e5d8c600544bac6c0aa20df446c1e9db44dc9a57e`.

## Inspect and reproduce

[Qualification receipt](../benchmarks/snapshot-revisits-v1.json) ·
[Raw authored evidence](../benchmarks/snapshot-revisits-raw-v1.zip) ·
[Report checks](../benchmarks/snapshot-revisits-landscape-qa-v1.json).

The fresh 191-file evidence archive passes all-file hashes and the offline reader.
Four rehashed altered-fact controls reject, then the restored positive passes.
Archived logs and source/driver copies retain the original failed iterations.
The reader rechecks retained evidence; it does not execute the binaries or
independently authenticate the archive.

```sh
python3 -m zipfile -e benchmarks/snapshot-revisits-raw-v1.zip /new/owned/revisit-evidence
python3 scripts/review-snapshot-revisits.py /new/owned/revisit-evidence
swift test --filter SnapshotRevisitTests
```

The default test command explicitly skips the native-model method. To exercise
actual Apple and installed Qwen embeddings, use a fresh owned output directory
and the already configured local Ollama server/model:

```sh
OSWIND_SNAPSHOT_REVISIT_NATIVE_OUTPUT=/new/owned/revisit-model-output \
  swift test --filter SnapshotRevisitTests
```

## Remaining acceptance

Natural desktop cadence, long-running power/storage behavior and normal signed
GUI/permission persistence still need acceptance. Exact pixels may add work for
carets or animation. Browser masking and attribution, full personal-device sync
and notarized distribution remain separate open gates. The project has not
established complete v0 parity or a top-three product rank.
