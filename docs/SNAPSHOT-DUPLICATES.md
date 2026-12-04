# Keep small changes in desktop history

The newer [window-revisit candidate](SNAPSHOT-REVISITS.md) preserves observed
returns and documents the latest local delivery. This page retains this
revision's qualification and package.

A native Vision fixture changes **“Tuesday” to “Friday”** in one small line.
The former 32×18 grayscale average scores this edit **0.677**, below its skip
threshold of 2, and can lose the update. The new capture path retains both OCR
sources and skips the identical repeat. The images and context are authored;
this is not a recording of a user's desktop.

[Tuesday fixture](assets/snapshot-duplicates/tuesday.png) ·
[Friday fixture](assets/snapshot-duplicates/friday.png)

## What changed

Snapshot duplicate checks now compare supported exact RGB source pixels with
bound color/layout interpretation, plus window/process/title/URL/text/scope
metadata. Unprofiled standard Device RGB is explicitly recognized. Other layouts
use a bounded normalized RGBA fallback; unsupported or oversized signatures do
not suppress capture. The cache retains only digests and source identities,
with at most 64 entries. No raw screenshot or accessible text is kept in it.

Hashing and the retained-source existence/content check run in an owned utility
worker. Deletion or changed searchable text permits a fresh observation. Manual
capture bypasses suppression. Privacy/masking checks remain before this work;
pause/settings/library boundaries cancel the worker and clear its cache. Producer
draining waits for its actual return, including an already-canceled operation.
A duplicate skip is not a claim that someone continuously read the screen.

Exact comparison may perform extra OCR or storage work for animations or a
blinking caret. That tradeoff still needs representative desktop/power measurement.
The retained raster-size field is a computed buffer budget, not measured peak RSS.

## Qualification and measured work

Runtime and qualified source: `11d1d30`.

- Full Debug: **3,078 passed / 219 explicit skips / zero failures**.
- Focused Debug, optimized and Thread Sanitizer: **220 passed / 8 explicit skips**
  each, zero failures or race reports. The eight native opt-in cases were not
  activated: browser/device proof, targeted capture soak and encrypted-volume capture.
- Eighteen dedicated methods cover small/color/metadata changes, row padding,
  grayscale fallback, supported Device RGB, bounded cache, source deletion/revision,
  privacy refusal, manual requests, failed OCR and actual cancellation ownership.
- Forty-eight selected Apple/Qwen case executions use authored context/pixels;
  twelve inactive cases include source-linked semantic retrieval. Three native
  Vision image pairs retain Tuesday and Friday. Twenty-four settings components
  are rendered; this adds no normal-GUI acceptance claim.

Function-only observations, 12 measured samples after three warmups per size.
Both fixture sizes report the source-RGB path. Values below are **median / p95**:

| Build | 1440×900 | 2560×1440 |
| --- | --- | --- |
| debug-final | 1.47 / 1.51 ms | 4.18 / 4.20 ms |
| optimized | 1.47 / 1.49 ms | 4.17 / 4.18 ms |
| tsan | 1.48 / 1.50 ms | 4.19 / 4.22 ms |

The old thumbnail is much cheaper (microseconds). These figures do not establish
capture FPS, GPU attribution, energy saving, sustained performance or competitor rank.
Earlier normalized-fallback timings and their outliers remain in the archive.

The first full run retains **3,076 passed / 219 skipped / one failed**: an older
JPEG-admission fixture rejected the sixth identity call, which became a pre-write
check after hashing was added. The fixture now rejects when its actual JPEG
appears, preserving empty-store/file cleanup assertions. Deliberately removing
only the final post-write identity check makes that corrected fixture fail.

Across three injected faults, six methods fail: four under restored grayscale-only
suppression, one with the final JPEG identity check removed, and one under restored
ICC-only eligibility. This is not an unchanged historical-runtime comparison. All original failed attempts remain retained.

## Local app for this revision

[Open the build folder](/Users/vibhusapra/Documents/OSwind-builds/2026-12-04-snapshot-duplicates-11d1d30)
contains `OSwind.app`, `OSwind.zip` and `build-info.json`.

This delivery uses the available **Apple Development** identity. Its default
Apple/identity-bound requirement matches the previous development probe across
changed runtime code; no explicit weaker requirement is installed. All 34 files,
canonical executable text, strict signatures, three isolated CLI checks and the
complete ZIP round trip verify. The prior delivered app stays unchanged.

ZIP: **25,808,684 bytes**, SHA-256
`226cf4f7e42c2be3ebef428c8d0359bcd51cabfa165d6c35b698f6309539945b`.

No private key is exported. No app is installed or launched by this packaging
check, and no TCC/keychain access rules change. The signing probe retains its
initial CN-vs-OU assertion and inline-requirement argument mistakes; corrected
verification preserves Apple's default requirement and rejects a valid ad-hoc app
with the same bundle ID. This does not prove interactive permission persistence.
Notarized distribution requires the separate
[Apple Developer ID/notarization workflow](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/).

## Inspect and reproduce

[Qualification receipt](../benchmarks/snapshot-duplicates-v1.json) ·
[Raw authored evidence](../benchmarks/snapshot-duplicates-raw-v1.zip) ·
[Desktop/narrow report checks](../benchmarks/snapshot-duplicates-landscape-qa-v1.json).

The fresh 235-file archive passes all-file hashes, PNG structure/CRC and the
scoped reader. Six rehashed altered-fact controls reject; the restored positive
passes. No common credential markers occur in curated evidence. The reader
recomputes retained facts; it does not execute binaries or authenticate the archive.
Four frozen engine sets and all 746 Swift/Package inputs stay unchanged.

```sh
python3 -m zipfile -e benchmarks/snapshot-duplicates-raw-v1.zip /tmp/oswind-snapshot-review
python3 scripts/review-snapshot-duplicates.py /tmp/oswind-snapshot-review
swift test --filter 'SnapshotDuplicate|SnapshotAdmissionTests'
```

Native-model exports and work observations require the explicit opt-in paths in
the retained driver. Ordinary tests do not start a server or download models.

PR #188's hosted native/lifecycle failures remain distinct: a media-lock ENOENT
in entity navigation and a recording-name readiness failure. Both pass once on
its unchanged local frozen engine; that neither assigns a cause nor fixes the
hosted failures. Parent #187's hosted jobs pass. No blind retry is performed.

Natural AX/SCK cadence, passive viewing/sleep/resume, sustained capture/power,
normal GUI/TCC, complete personal sync and signed distribution/updates remain
open. The host is still locked. The old failed manual soak stays failed.
All 83 feature states remain unchanged; full-v0 parity/top-three ranking is unproven.
