# Keep useful history during passive viewing

The later [snapshot recall build](SNAPSHOT-DUPLICATES.md) is the newest local
development delivery; this page retains the inactivity component qualification.

**Settings → Capture → When inactive** now has an explicit choice:

- **Pause after 2 minutes** keeps the existing default.
- **Continue with slower checks** permits desktop capture after two minutes
  without keyboard, mouse or tablet input. Snapshots and accessible text use
  at least 30 seconds between automatic attempts; replay uses 30–45 seconds.

Low Power Mode and thermal pressure still apply. Snapshot/text inactive
intervals are 30 seconds normally, 90 seconds with either constraint, and 270 seconds
with both. Replay remains within its existing validated 45-second maximum.
Bound replay supervision slows from 0.5 seconds to 5 seconds during this mode;
each admitted frame still receives fresh full privacy/context checks.

This does not keep the Mac awake, bypass lock or permissions, start a service,
or change capture scope. Audio and clipboard settings remain independent.
Unchanged pixels still skip OCR/admission; unchanged text can extend a bounded
observed span. Gaps between observations remain unobserved time, not proof that
someone kept watching or reading.

## Admission and lifecycle

Repeated automatic/app-switch requests during the inactive budget do not read
context, pixels or text. Manual snapshots/text and explicit replay requests
keep their deliberate inactivity bypass. Untargeted manual replay now also
uses that bypass; focused-context, lock, permission and exclusion checks remain.
An unknown/nonfinite/negative automatic input age refuses capture, including
when slower checks are selected.

The setting persists in ordinary settings and quiet backups. Missing, malformed
or unknown values decode to the default pause policy. Quiet restoration preserves
the preference while disabling capture/services. Changing the preference
invalidates in-flight capture; text-only capture also requires agreement with
the saved setting before it reads context.

Each automatic timer belongs to its capture epoch. A callback that finishes
after pause or a settings change cannot arm another timer or replace the newer
schedule. Normal replay stop cancels slow supervision and still finalizes
already admitted content; producer draining joins its actual close.

Intentional cadence skips preserve only the previous text-observation digest.
The next sample still checks its complete binding, clock/gap and stored source.
Lock, permission, invalid clock and privacy refusals break continuity. This avoids
creating duplicate text records merely because an early automatic request was
throttled, while retaining the distinction between sampling and continuous use.

## Current evidence

Focused Debug, optimized and Thread Sanitizer each pass **170 methods,
zero skips/failures and no sanitizer reports**. The full Debug suite passes
**3,061 methods with 218 explicit skips and zero failures**. One existing wake
lifecycle method skips because its unlocked-session/thermal prerequisite is
unavailable; its gate is preserved. The focused cohort
includes default/malformed settings, all profiles and power combinations,
context/privacy/clock guards, quiet restore, settings persistence, symlink refusal,
timer epoch ownership, manual replay, and a real Foundation timer admitting its
next authored frame before pause. No native desktop or audio content is sampled.

Native local-model checks cover twelve existing selected-model capture cases
plus four new inactive automatic-start cases across snapshots/text and Apple/
Qwen. Vision OCR, source admission, automatic selected indexing and semantic
retrieval are real; pixels, context, idle age and clock are authored controls.
Each inactive case defers twenty early requests without context/pixel work,
then skips unchanged pixels or extends one two-sample text source with a 30-second
observed gap. Software H.264 clips at 30/45 seconds are decoded at the beginning
and near the end, checking duration, dimensions and authored pixel colors.

Three deliberate fault controls restore unconditional post-capture rearming
and ignore the manual inactivity flag; all three fail. These are controlled
behavior regressions, not an unchanged historical-runtime run.

The first native inactive cohort catches two issues: waiting for the early
source counter precedes the completed capture callback, and throttled text
checks incorrectly clear the prior cursor. The fixture now waits for callback
completion; the production cursor bug is fixed. Original failed records remain.
An initial compilation attempt also catches an actor-isolated default initializer;
the test seam now constructs its default on the main actor.

The normal development package verifies its own canonical executable text, strict
ad-hoc signature, three isolated CLI checks, all 34 app files and the complete
ZIP round trip. Its four frozen engine sets and 744 Swift/Package inputs remain
unchanged. The fresh 214-file evidence archive passes its offline reader; five
rehashed altered-fact controls reject, and the restored positive case passes.
No common credential markers occur in the curated evidence.

Eight owned settings components
cover both choices, appearances and widths in each focused mode. Compact
reduced/light and reduced/dark, plus regular pause/light and pause/dark, are
visually inspected. These renders check the component, not full app interaction.

Native UI interaction, real passive viewing, actual automatic AX/SCK cadence, sleep/resume, sustained resource/battery
budgets and the 24-hour natural-capture gate remain open. The Mac is currently
locked; no new physical capture run is started and the old failed manual soak
is not restarted or reclassified. F011 stays partial and F013 stays TODO.


## Local development app and reproduction

[Open the build folder](/Users/vibhusapra/Documents/OSwind-builds/2026-12-02-capture-inactivity-3fbb266)
contains `OSwind.app`, `OSwind.zip` and `build-info.json`.
Runtime source: `3fbb266`; qualified test head: `04e2ff9`.
The ZIP is 25,777,654 bytes, SHA-256
`dda7c123b1169bac77c0a45cc0ed2115540468f0c3d2a10c1f001b870182210e`.

This is an ad-hoc development build. No Developer ID Application identity is
available, so signed distribution, notarization and normal GUI/TCC acceptance
remain open. No certificate/private-key material is retained in these receipts.

[Qualification receipt](../benchmarks/capture-inactivity-v1.json) ·
[Raw authored evidence](../benchmarks/capture-inactivity-raw-v1.zip) ·
[Desktop/narrow report checks](../benchmarks/capture-inactivity-landscape-qa-v1.json).
The report still compares 24 offerings and all 83 unchanged acceptance states.

```sh
python3 -m zipfile -e benchmarks/capture-inactivity-raw-v1.zip /tmp/oswind-inactivity-review
python3 scripts/review-capture-inactivity.py /tmp/oswind-inactivity-review
swift test --filter 'CaptureInactivity|ReplayInactivity'
```

The offline reader rechecks retained logs, authored case facts and package
receipts. It does not execute archived binaries or authenticate the archive.
Actual local-model checks require the explicit opt-in paths in the retained
qualification driver; ordinary tests do not start a server or download models.
