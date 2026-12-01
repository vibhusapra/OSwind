# Bounded multi-part evidence excerpts

Runtime `b239710` fixes a concrete source-coverage failure: a long note is retrieved in full, but two bounded excerpt windows omit its owner and region while including its deadline and capacity. The [interactive review](multipart-evidence-review.html) shows actual before/after source positions and local-provider answers. The [receipt](../benchmarks/multipart-evidence-excerpts-v1.json) and [raw archive](../benchmarks/multipart-evidence-excerpts-raw-v1.zip) retain all failures, engine identities, source ranges, measurements and responses.

## Behavior

The existing one/two-window selector remains the baseline. If query terms are still uncovered and the budget permits, selection tries three and then four nonoverlapping windows. Each raw window has at least 80 UTF-16 units. An extra split is accepted only when its aligned output retains every previously visible **scanned match occurrence** and adds a distinct query term. The existing query normalization, prefix/plural/Unicode matching, literal text slicing, word/grapheme alignment and omission markers remain. A single window that already covers the terms avoids the additional coverage work.

This applies through the existing note, audio and visual evidence renderers. Audio/frame annotations continue to address original source positions and offsets. The prompt, model defaults, privacy and storage policies are unchanged; the [expanded prompt experiment](ANSWER-GUIDANCE-EXPERIMENT.md) remains rejected and reverted.

Matching terms do not prove entailment. Shorter windows can omit surrounding qualifications or unrelated context even while retaining the matched words. The retention rule covers the existing first 256 accepted matches per term and up to 256 speaker anchors, not every possible match in an arbitrary source. More than four distant clusters, repeated terms and long anchors can remain incomplete. Existing 16-span/frame annotation limits remain. The raw budget stays 40–12,000 UTF-16 units before existing composed-character expansion and leading-word trimming; there is no new hard byte/token guarantee. Ellipses and bounded-source warnings remain visible.

## Qualification

- Seven functional controls cover three/four distant facts, Unicode, dense/summary behavior, the actual evidence-only AnswerEngine, speaker annotations and frame offsets. Before the change, six methods fail with 15 assertions; the dense/summary control passes. Earlier five-method red and intermediate green observations remain retained.
- **151 selected methods pass in Debug, optimized and Thread Sanitizer**, with zero skips/failures and no race reports. All three actual engines and their executable/resource companions are frozen without rebuilding.
- The existing CI query filter gains this seven-method class, with no new runner or changed recording/native/browser commands. The exact new **99-method selection passes on the same frozen TSan engine using `--skip-build`**. Its updated reviewer rejects ten empty, old/broad-scope, duplicate, missing, failed, skipped, wrong-module or raced controls. This is a local selection, not a current hosted whole-suite claim.
- Six counterbalanced fresh-process runs use the actual retained optimized before/after engines: three runs per condition, two excluded warmups and 15 measurements for each of nine authored cases. All **810 observations** remain. A separate reader reconstructs source/query hashes and UTF-16 ranges, confirms retained scanned matches, and rejects six altered records. The initial build-time 135 measurements are retained outside the matched aggregate.

Representative median-of-run-median selection costs are **0.2198 → 0.2253 ms** for three separated facts, **0.3434 → 0.3548 ms** for four, and **12.9543 → 13.0088 ms** for a 760,104-unit source. Dense one-window, small-budget, unanchored and summary probes return identical ranges. The 24-term probe gains two terms but still includes only four. Timings describe a shared M5 Max host; caches, load and thermal state are uncontrolled. They exclude retrieval, hydration, generation, rendering and energy and establish no speed ranking.

## Actual local-provider diagnostic

One natural-language question asks for the four facts in the same authored long note. Both retained optimized CLI engines use the same source ID/full text, existing Apple embeddings, exact retrieval, literal interpretation and no conversation history. Only `EvidenceText.swift` differs among their production/test/dependency inputs. Model/server identities are stable; no key, paid inference or user history is used.

All six planned responses return. Before, Apple, Qwen3.5 4B and Gemma4 E4B each give the deadline/capacity and leave owner/region unavailable. After, each names Lina, Oslo, Thursday and 640 with source [1]. Actual evidence-only responses separately show two original facts before and all four after. Every response is retained and read against the source in Codex engineering review; five changed-record controls reject missing/duplicate attempts and changed answer/source/plan identities.

This is one authored question with one observation per provider/condition, not independent human annotations, a factual-accuracy rate or natural-history generalization. Local sampling remains at temperature 0.2; Apple assets are not fingerprinted, and Ollama model/version identities are server-reported. Previously retained model failures remain unresolved by this component improvement.

## Delivery and review

The normal development app passes its own canonical executable code sections, strict ad-hoc signature, exact authored-note-ID keyword search and every-file ZIP/signature round trip. All **34 copied app files** and the strict signature are reverified in the local delivery folder. Archive: **25,700,779 bytes**, SHA-256 `663ac6f83753a245140adb5f6648dd94d656fdd9c79283eb445fdbba18294fff`. It is not notarized.

The self-contained review page is tested and visually inspected at 1600 and 390 pixels: all three provider choices and both source-window modes work, literal source text is preserved, and there is no page-level overflow, script error or external request. The first closed-disclosure visibility-wait mistake and earlier legend placement are retained; final screenshots use the recorded final HTML hash. [Page QA](../benchmarks/multipart-evidence-report-qa-v1.json).

The [separate hosted reuse receipt](../benchmarks/ci-guard-reuse-hosted-v1.json) retains the first completed consolidated job at exact descendant `d57b991`: recording 203 defined / 201 passed / two skipped, browser Debug/TSan each 191 passed / one skipped, query Debug/TSan each 85 passed. Its product, tests, dependencies, scripts, resources and workflow match `3dc12b9`; only experiment documentation/evidence differs. These older-head checks do not qualify this new excerpt head or resolve the original media-lock cause.

The same prior descendant's [separate native whole-suite run fails](../benchmarks/answer-guidance-experiment-hosted-v1.json): **3,201 methods / 2,993 passed / 207 skipped / one failed**. `testCancelledOwnerExportJoinsActualWorkerBeforeLibraryClose` fails the final whole-fixture storage-byte equality assertion, after its join/store-close checks. Which account changed is not recorded. A neighboring test drains other-peer delivery before its baseline; that is an investigation lead, not an established cause or fix. The complete failed log remains retained and was not retried. Narrow excerpt checks do not resolve that separate failure.

F031 and all 83 feature statuses remain unchanged. A fresh read-only packaged-CLI observation still finds the desktop locked; its existing screen/accessibility grants do not prove normal-app setup. Actual 24-hour capture/energy, physical-device sync, production distribution, complete v0 and top-three acceptance remain open.
