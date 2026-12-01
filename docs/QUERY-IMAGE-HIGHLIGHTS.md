# Query-matched OCR highlights

Opening an image source from a text query enables OCR highlights and selects **Search matches**. The inspector can switch to **All OCR** or hide highlights. Matching uses the same lexical prefix, small English plural and Unicode/diacritic rules as source excerpts. A matching OCR line is outlined as a line; OSwind does not guess word rectangles. Semantic image similarity with no matching OCR text shows an explicit no-match message instead of outlining unrelated text.

Retained screenshots, guarded semantic-image previews and sampled replay frames share the overlay. Replay continues mapping bottom-left Vision coordinates into the letterboxed video rectangle. The exact region array, query and mode gate asynchronous publication; a changed frame cannot reuse an earlier selection. Cancellation/departure discards late work. Selection runs in a utility task and does not read media, call a provider, change sources or acquire device permissions.

Large or malformed imported metadata is bounded: at most 4,096 regions, 8,192 UTF-16 units per region, 1 Mi UTF-16 total, 2,048 query units and 256 drawn boxes. Nonfinite/out-of-image geometry is omitted. Scan and display limits are visible; a bounded scan cannot claim that the complete source contains no match. Complete source text remains available separately.

## Qualification

Runtime `751a717` passes **85 selected methods / zero skips / zero failures** in Debug, optimized and Thread Sanitizer, with zero race reports. The selection includes ten new behavioral controls plus existing source-open/read/write, image, visual-source and replay regressions. Actual native Vision recognizes an authored three-line image and locates only the budget line. This is owned-pixel OCR, not live desktop capture. A separate opt-in benchmark method passes on the same actual optimized engine without rebuilding. No current whole-suite execution is claimed.

The first selection ran 49 core methods but omitted the App namespace; its wrapper refused qualification. The missing 36 App methods passed on the identical checked engine. Corrected complete 85 selections then pass on final source. Earlier runs and native sample revisions remain retained.

Six native source-inspector scenes render in light/dark. Three representative modes are manually reviewed: matching line, All OCR and honest no-match. Visible controls/boxes are aligned; lower source content continues in the existing scroll viewport. Initial singular-label and sample loading-state issues are corrected without changing capture guards. The fresh normal development app matches its own canonical executable code sections, strict ad-hoc signature, exact authored-note-ID search and every-file ZIP/signature round trip. It is not notarized.

## Current component measurements

Fifteen warm observations follow two warmups per case on this Apple M5 Max host. The input arrays are authored and already in memory. All 135 timed observations and independent expected-index assertions are retained. P95 is nearest rank (the maximum for 15 samples). These measurements exclude source hydration, SwiftUI drawing, media decoding, capture, energy and competitor products.

| Regions | Mode | Median ms | P95 ms | Boxes drawn | Scan limited |
| ---: | --- | ---: | ---: | ---: | --- |
| 200 | matching | 0.4045 | 0.4103 | 20 | false |
| 200 | absent | 0.3765 | 0.4412 | 0 | false |
| 200 | all | 0.0012 | 0.0013 | 200 | false |
| 2000 | matching | 3.7108 | 3.8706 | 200 | false |
| 2000 | absent | 3.7253 | 3.8620 | 0 | false |
| 2000 | all | 0.0075 | 0.0076 | 256 | false |
| 100000 | matching | 7.5412 | 7.9461 | 256 | true |
| 100000 | absent | 7.4982 | 7.7158 | 0 | true |
| 100000 | all | 0.0147 | 0.0148 | 256 | true |

At 100,000 regions, selection intentionally inspects only the declared bounded prefix. Its timing is not full-array search performance. All-OCR drawing is capped too. [Qualification and all measurements](../benchmarks/query-image-highlights-v1.json) · [Raw inputs/logs/measurements](../benchmarks/query-image-highlights-raw-v1.zip) · [CI log admission](../benchmarks/query-image-highlights-ci-v1.json).

F024 remains partial while natural interactive capture/source/replay acceptance and the existing wider source lifecycle/device gates remain open. This adds no whole-v0 parity or top-three claim. The existing browser-proof, sync, energy and distribution limitations still apply.
