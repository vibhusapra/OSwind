# Complete technical-question retrieval transfer

The unchanged normal `6de51f7` app completes **1,518 attempts per Apple/Qwen profile** on all 17,405 BEIR CQADupStack webmasters documents, 506 published test queries and 1,395 relevance pairs. Both profiles finish with zero failures, warnings or fallback. All 506 keyword result orders are identical. Profile selection was recorded before opening this domain's questions/labels; no prompt, fusion, cutoff, default or weight changes.

[Inspect all 506 cases](technical-retrieval-review.html) · [Full qualification and per-query results](../benchmarks/technical-retrieval-transfer-v1.json) · [Five-part raw archive index and checksums](../benchmarks/technical-retrieval-raw-v1.json)

| Profile | nDCG@10 | Recall@10 | Recall@100 |
| --- | ---: | ---: | ---: |
| Keyword, both | 0.314124 | 0.391205 | 0.587719 |
| Apple hybrid | 0.196199 | 0.330440 | 0.544168 |
| Apple semantic | 0.020326 | 0.034908 | 0.082175 |
| Qwen hybrid | 0.438893 | 0.531066 | 0.787159 |
| Qwen semantic | 0.428319 | 0.527509 | 0.787159 |

Qwen hybrid improves on keywords for 172 queries, regresses on 30 and ties on 304. These normalized ranking/recall metrics are not answer accuracy. This confirms a second complete-domain advantage for the existing Qwen profile; it establishes no model-only causality, training-data decontamination, personal-desktop relevance, generated-answer quality, controlled speed/energy or competitor ranking.

Each independent reader checks all 1,518 executed questions/replies, 151,642 full returned source bodies and every score, alongside all 17,405 native originals. Six altered receipts reject and two positive reviews pass. Semantic controls update their receipt hashes before rejection; an extra source is inserted through the actual packaged CLI into a separate database copy. All 4,564 original candidate response/metadata/database pins remain unchanged. No inference is rerun for these controls.

Separate immutable snapshot checks validate **18,663 stored vectors per profile**: 17,405 parent vectors and 1,258 passage vectors. Every value is finite/normalized, typed content hash matches its original, and all 292 long sources have complete ordered UTF-16 coverage. Apple has 292 required passage manifests; Qwen additionally records empty manifests for short sources, totaling 17,405. The first reader's unnecessary short-Apple-manifest requirement is retained as a corrected validator assumption. Grapheme partition choices are not independently reconstructed.

The same isolated public-data redaction exception preserves original strings in both libraries. Qwen is seeded through native backup/restore from an independently cloned baseline. Model tag/version and package-file identities remain stable. Earlier SciFact weight-blob checks are separate and were not repeated here. The newer `97c8572` import-routing app has its own qualification; these retrieval scores use the frozen normal `6de51f7` app.

The official source ZIP is 5,343,728,040 bytes. The first whole download refuses at its declared 512-MiB cap. Conditional HTTP ranges then retrieve only this domain's three members with stable ETag/length and complete selected-member ZIP CRC/SHA-256 checks. A first decoded-query cap also refuses and remains retained. The 506-row query file carries large unused metadata; a 47,480-byte projection retains every original query ID/text/title and omits only that field. Original source bytes and projection receipts remain local. No whole-archive MD5 claim.

The 9,248-file raw archive is 211,690,184 bytes, distributed in five numbered parts. Actual public parts are rejoined, every entry hash is checked through fresh extraction, and the offline reader passes without models or an installed app. It explicitly reports `actualAppFilesReverified=false` unless an actual matching package is supplied. Duplicate seed/backup data, binaries, unused query metadata and normal history are omitted. The original renderer/first QA remain in that archive; the final repository renderer adds deterministic source ordering and archived-metadata lookup. Two different hash-seed runs reproduce the final HTML byte for byte, and all four final screen samples are separately visually inspected.

From a fresh extraction:

```sh
python3 source-programs/review-technical-retrieval-archive.py --root .
```

For the final deterministic page, run the current repository renderer against the extracted root and its `qwen-v1` directory. Actual package verification optionally takes `--app /absolute/path/to/the/frozen/6de/OSwind.app`. The raw original drivers retain historical paths and are not offline replay commands.

Sources: [BEIR original dataset/download record](https://github.com/beir-cellar/beir/wiki/Datasets-available), [BEIR dataset card and declared CC BY-SA 4.0 metadata](https://huggingface.co/datasets/BeIR/cqadupstack/blob/main/README.md), and original posts linked by ID at `https://webmasters.stackexchange.com/questions/{originalID}`. Dataset attribution/licensing stays separate from app source licensing. No unselected domain question/label bodies were extracted or inspected.

A separate replay exactly reconstructs all 300 previously published Apple SciFact hybrid rankings: 67 relevant keyword top-10 occurrences are displaced and four added; 34 keyword first results fall below the hybrid top ten. No fusion adjustment follows from that observed test set. If these transfer results guide future tuning, they become development evidence and a different untouched domain must confirm the change.

All 83 feature statuses and full-v0 gates remain unchanged. Sustained capture/energy, physical permission/audio/UI, two-Mac/provider, broader answer quality and notarized distribution remain open.
