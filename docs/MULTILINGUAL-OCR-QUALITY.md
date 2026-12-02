# Multilingual OCR: complete authored fixtures and retained limits

[Inspect all105cases, actual images, line boxes and source text](multilingual-ocr-review.html) · [Every score/output](../benchmarks/multilingual-ocr-quality-v1.json) · [Qualification/raw archive](../benchmarks/multilingual-ocr-qualification-v1.json) · [Pre-inference protocol](../benchmarks/multilingual-ocr-protocol-v1.json).

The existing source97c8572 native OCR behavior is unchanged. This adds two explicit native measurement tests, independent Unicode scoring, reproducible authored inputs, CI collection/scoring/artifact steps and an offline interactive review. The proposed automatic reading-order change is rejected and both production OCR files are restored exactly. All83feature states remain unchanged.

## Fixed matrix and exact scope

The corpus is committed before inference at preparation commitbe65551. It contains one authored four-line text for each of the30identifiers returned by this Mac’s accurate Vision revision3catalog, three unsupported controls (Greek/Hindi/Hebrew), and English/Japanese plus English/Arabic mixtures. Three styles yield105cases:36-point light,20-point light and24-point dark, each on1600×900pixels. Native CoreText layout and font fallback are retained. Every source fits its frame and has zero missing visible glyphs.

Arabic/Najdi and Norwegian/Bokmål identifiers deliberately share text, producing99distinct rendered image hashes. These identifiers are not30independent languages or a representative natural-desktop sample. The catalog’s unusual `vi-VT` identifier is retained as returned. Fonts and macOS26.6.2are part of this particular observation; no older-OS or cross-font generalization follows.

The actual `VisualOCR.regions(CGImage)` and `SnapshotCaptureEnvironment.recognize` paths each process all105inputs. A separate known-language Vision diagnostic uses the fixed original language identifiers for the96supported or mixed cases; unsupported controls remain unrequested in that diagnostic. It is not the shipping profile. Its scores do not fix the compact-Arabic or mixed-order failures.

| Group | Cases | Mean visible CER | Visible exact | Space-aware exact | Within5%CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| Native-supported single-language |90|0.6948%|83|82|87|
| Mixed language |6|29.1667%|3|3|3|
| Unsupported controls |9|97.5876%|0|0|0|
| All inputs |105|10.6268%|86|85|90|

CER is Levenshtein edit distance over NFC-normalized Unicode codepoints divided by the original codepoint count. Primary visible CER removes Unicode whitespace; secondary space-collapsed CER retains word boundaries. Case, diacritics and punctuation remain significant. The raw UTF-8 exact match count is also retained. CER can exceed100%through insertions. Five percent is a predeclared descriptive band, not a general accuracy guarantee. Line-order displacement counts as edits even when every individual line is recognized correctly.

Both shipping paths have identical text and geometry on all105restored Debug cases. Initial default baseline and final restored Debug have105byte-identical images, original text results and regions. Final Debug/optimized/TSan each pass both measurement methods with zero skips/failures/race reports, and all105per-case metrics match across the three builds. Passing the collector means complete collection and structural checks; it does not establish language-quality success.

## Reading-order proposal and native counterexample

The mixed English/Arabic flow recognizes allfourlines correctly but groups English before Arabic. A proposed rule sorts vertically disjoint line boxes from top to bottom. That improves the three English/Arabic matrix cases and the two new English/Arabic flow layouts, while preserving every line’s text and box.

Before any successful native layout execution, five additional fixed layouts are selected: mixed English/Arabic flow, mixed English/Japanese flow, aligned English columns, aligned English/Arabic columns and staggered English columns. Two styles produce10cases. They exercise original-config native Vision, the actual CGImage helper, native snapshot closure and a synthetic BGRA CVPixelBuffer path. No physical capture is involved.

The proposed rule interleaves the large staggered-column case, changing a correct native column order. One preservation assertion fails despite seven passing geometry unit methods. The proposal is rejected, its exact source/log/engine manifest/results retained, and its unit file moved out of shipped tests. Current product source is restored byte-for-byte. The final native collector preserves the native order across all10layouts and all three product paths. This does not resolve the mixed-flow order limitation.

The first layout fixture attempt fails compilation because a buffer variable is redeclared. It produces no native layout observations. The name correction and added staggered counterexample are frozen before the first successful layout collection. Neither compiler failure nor proposed-order failure is hidden as a passing product run.

## Exploratory macOS26structured-document pilot

Apple’s [`RecognizeDocumentsRequest`](https://developer.apple.com/documentation/vision/recognizedocumentsrequest) exposes structured document text, paragraphs, tables and lists. A separate source-frozen pilot selects three diagnosed cases after the legacy baseline: mixed English/Arabic, staggered columns and Hindi. Its automatic language detection and language correction are enabled; other settings stay native defaults.

The new API returns the same mixed-language grouping (58.33%visible CER), preserves the native staggered-column order (0%CER) and returns whitespace for the Hindi input (100%visible CER). Its observed catalog also has30identifiers. This three-case exploratory probe supports no broad API-quality or speed comparison. No product model/default/provider/API is changed. Raw Codable observations, options, catalog, source and process receipts are retained; the standalone probe executable is excluded from public evidence.

## Independent readers, controls and delivery

The matrix reader imports no Swift collector, Vision or scorer output. It verifies all105case/image IDs, original UTF-8 ground truth, image hashes, frame/glyph admission metadata, catalog support categories, raw line joins and finite positive geometry, then independently computes every metric. A separate layout reader checks original text, exact native/product orders, image equality and the rejected proposal’s one column regression/two additional flow gains.

Eight offline Unicode/corpus contracts cover canonical equivalence, preserved diacritics/case/punctuation, word-boundary loss, zero-width characters, absent scripts, insertion rates above one and the complete denominator/declared aliases. Five altered evidence overlays reject: missing case, changed original text, wrong image, forged support category and zero-width native box. An untouched overlay passes and all original files remain unchanged. These are consistency/admission checks, not authentication against a wholly rewritten archive or proof of neural execution from hashes.

The raw archive retains source-frozen inputs, all five actual native engine manifests, baseline/proposed/final outputs and images, failed compiler source/logs, proposal source, independent readers, controls, native document pilot and browser QA. Engine/probe binaries, model caches and private desktop history are excluded. Fresh extraction and independent readers verify the public archive. Reproduction uses Python3for the readers and the exact Swift source/fixture flags for native collection; no screen/audio permission is needed for these authored images.

The standalone review embeds100distinct images (99matrix plus the column counterexample), has no runtime network dependencies and provides all105selectors, exact filters, native line-box overlays, source-size viewing, diagnostics and case JSON copying. Desktop1600×1000and narrow390×844controls pass with zero page overflow, script errors or remote requests. Clipboard verification uses an isolated stub rather than the general clipboard. Saved screenshots are visually reviewed. An initial renderer newline-escaping error is retained and corrected without native/metric changes.

CI now configures both explicit native collectors, independent matrix/layout readers and artifact retention; eight offline contracts are configured in the benchmark job. This is configured coverage, not a claim that the new hosted head has run or passed. Full-v0 physical capture/energy, broader language/layout quality, two-Mac/provider and signed-distribution gates remain open.
