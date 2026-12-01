# Grouped citation warnings

Runtime `7a6da31` fixes a false missing-citations warning observed in the retained Gemma answer using `[2, 3]`. Comma-separated source numbers now accept surrounding whitespace, duplicates and line breaks. Every number is checked: a valid `[1]` elsewhere cannot hide an out-of-range or oversized number in a group. Failed integer conversions remain invalid references instead of disappearing.

Only `AnswerEngine.citationWarnings` changes. The original prompt, Apple claim guide, retrieval, provider settings and all other `AI.swift` bytes match the preceding base. The [expanded guidance experiment](ANSWER-GUIDANCE-EXPERIMENT.md) remains rejected and reverted. Source cards, response text and persistence behavior are unchanged.

The [receipt](../benchmarks/grouped-citation-warnings-v1.json) and [raw evidence](../benchmarks/grouped-citation-warnings-raw-v1.zip) retain the actual red/green logs and inputs. Before the fix, the thirteen-method EvidenceText selection has eight passed and five failed methods, with ten assertion failures. Six initial controls exercise the observed grouped form, whitespace/mixed references, invalid source ranges, zero, overflow and unsupported bracket syntax.

The final selection passes **66 methods in Debug and optimized builds**, with zero skips/failures. A seventh new method reads all **72 retained model answers** from the preceding frozen experiment and checks their citation syntax against their actual supplied source counts. Those answers include known factual/completeness errors; this test does not label them correct. The earlier 65-method Debug pass predates that additional replay test. Both final actual engines and their adjacent executable/resource companions are frozen without rebuilding.

The normal development app passes its own canonical executable code sections, strict ad-hoc signature, exact authored-note-ID keyword search and every-file ZIP/signature round trip. All 34 copied app files and the strict signature are reverified in the local delivery folder. The archive is **25,699,582 bytes**, SHA-256 `632262fb1081d444f18514225d4a6032bc81b967a5847d82e3b1149f3e5b3b4e`. It is not notarized. There is no new model inference, local TSan or whole-current-suite qualification claim for this patch.

Citation syntax and valid source ranges do not establish factual support, entity correctness or requested-part coverage. Ranges such as `[1-3]` and mixed text such as `[1,x]` are not valid comma groups. This is not a universal reference grammar or a semantic validator. F031 and all 83 feature statuses remain unchanged; full-v0, device, power, distribution and ranking gates remain open.

## Prior query-highlight hosted qualification

Exact prior head `1d19787` now has all four hosted jobs successful in [run 46743761636](https://github.com/vibhusapra/OSwind/actions/runs/46743761636). The initial native whole selection has **3,197 methods: 2,990 passed, 207 skipped, zero failed**, followed by successful native opt-in, packaging and CLI steps. Recording and harness jobs also pass.

The browser job initially never acquired a hosted Mac runner. Its isolated retry passes both browser selections at **192 defined / 191 passed / one skipped** each, and both query selections at **85 passed / zero skipped** each, with no failures or race reports. Original successful jobs were carried rather than rerun. An initial local extraction omitted the browser reviewer's required filter; that invocation remains retained and the corrected read-only review uses the unchanged filter from the exact workflow. It does not replace a failed hosted test or rerun a successful job.

The [hosted receipt](../benchmarks/query-image-highlights-hosted-v1.json) and [raw logs](../benchmarks/query-image-highlights-hosted-raw-v1.zip) preserve those separate observations. They qualify the prior query-highlight head, not this newer warning fix. The earlier `3319811` media-lock failure's cause remains unresolved; subsequent passes do not establish its cause.
