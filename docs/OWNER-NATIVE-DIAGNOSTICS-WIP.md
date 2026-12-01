# Owned owner-app vault diagnostics

## Current recording transport qualification — 5eac92b

Whole optimized: **2,946 passed / 192 skipped / 0 failed**. Resolved 46-class TSan with explicit native Keychain/APFS and recording flags: **broad 962 passed / 23 skipped / 10 fixture-setup failures; corrected ten unchanged methods passed on the same engine without rebuild, zero race reports**. Completed-run actual engines, known prior frozen engines, original failed probes and per-run corpora remain retained. The incomplete v2 never saved its final engine identity. Prior v2 sanitizer stops after 227 passes/two skips without a final exit; that attempt is incomplete. These controls neither establish a cause for older unrelated detach failures nor prove physical GUI interaction or distribution readiness. Published predecessor c19 CI succeeded; new publication-head CI is a separate gate. [Current scope](RECORDING-DETAILS-WIP.md#recording-session-transport-and-reviewed-restore--5eac92b) · [Receipt](../benchmarks/recording-session-transport-v1.json).


## 58ed3b0 recording erasure follow-up

The no-edit recording reconciliation/required-graph audit production snapshot passes scoped 34-class Debug 826 passed / 20 skipped, optimized 828 passed / 18 skipped and Thread Sanitizer 826 passed / 20 skipped, zero failures or race reports, including the retained owned APFS/Keychain controls. The exact sanitizer exit is saved before retention. Two later test methods have separate optimized results on identical production inputs; no unchanged broad replay is used for provenance. The fresh normal ad-hoc package passes actual-own-canonical-product and ZIP/signature checks. These results do not explain or erase the earlier unrelated owner/peer failures, prove physical interaction, or promote full v0. CurrentTSan generated images are 2×; only the optimized 1x set is byte-identical to prior reviewed outputs. [Recording scope and failures](RECORDING-DETAILS-WIP.md#no-edit-erasure-reconciliation--58ed3b0) · [Receipt](../benchmarks/recording-reconciliation-v1.json).


## Recording-original runtime qualification — 9805caa

The substantive recording-original/reassignment runtime passes selected Debug 807/20, optimized 810/18 and Thread Sanitizer 807/20 (passes/explicit skips), with zero failures or race reports. The 33-class selections include real owned APFS/Keychain owner/peer/source-work/vault joining and recording-name/Calendar lifecycle controls. Exact current sanitizer exit zero is saved before retention; both tested engines and original failures remain preserved. A separate normal canonical app passes signature/product-code, packaged CLI and ZIP round trip after correcting a cross-build comparison boundary without rebuilding. Historical failures and their unproved causes remain visible. These fixtures establish no physical two-Mac/provider, signed interactive/EventKit, capture-quality, controlled-power or production acceptance. [Qualification](../benchmarks/recording-original-recovery-v1.json) · [Raw evidence](../benchmarks/recording-original-recovery-raw-v1.zip).

## 2026-11-04 hosted follow-up

Exact head `5b48f48`, run 41821091284, completes with all three jobs successful, including the full native packaging/process sequence. Its complete native log and name artifact digest are retained in the [calendar receipt](../benchmarks/recording-calendar-v1.json). This establishes that runner’s successful pass; it does not identify the causes of the earlier PR165 final-detach or initial-create Resource-busy failures below.

The intervening `656a2ca` native job 126529004012 is terminal failure: native test stages pass, then artifact upload steps 19 and 22 fail with `Failed to CreateArtifact: Unable to make request: ENOTFOUND`. Later stages are skipped. The full original log/metadata and failure receipt are preserved. No terminal jobs were rerun to replace their outcomes. Current calendar-source publication is a separate CI gate.

PR165's original hosted native job failed the final detach assertion in `testNativeSavedApprovalSurvivesDetachAndUnlockReturnsOnlyRecovery`. Its benchmark job passed. The full failed log and uploaded artifact are retained locally. The artifact's digest matches CI, but its traces belong to the earlier core-native step; the failed owner-app step had no native observer. The cause remains unproved.

The app session now accepts an internal vault-construction dependency, whose default still constructs the ordinary public `LibraryVault`. Owned owner-addition fixtures supply the existing internal native-driver observer through that dependency, covering the application's real lock, unlock and status operations. No global observer or production environment switch is added.

Fixtures retain bounded native summaries, labelled operation phases and this process's handles belonging to the owned fixture or mounted volume. Inventory stdout is omitted. The exporter rejects generated credentials and redacts owned paths before writing. Successful teardown saves diagnostics before deleting the fixture; exceptional teardown preserves its report. CI exports these separately as `owned-owner-addition-vault`, including on failure. The final-detach assertion and its existing wait remain unchanged. Observation can perturb timing; a successful observed run does not explain the original failure.

Local development evidence before porting to the PR branch:

- An initial diagnostic assertion referenced the wrong result field and failed compilation. Its original source and log are retained; no runtime test was claimed.
- Corrected owner-app selection: **29 passed, one explicit component-render skip, zero failures**. Three real owned encrypted APFS/generated login-Keychain fixtures produced 176 native calls, all status zero. The saved-approval recovery's application final detach is present in its trace, status zero; its pre-mutation snapshot has zero mounted-volume handles.
- On the same retained binary, without rebuilding: **108 passed, five explicit skips, zero failures** across vault sessions, source-work sessions, peer membership and recording models. All pinned inputs and previously retained actual engines remained unchanged. These selections do not complete the whole suite or hosted qualification.

Actual engines, original failed compilation, source snapshots, input hashes, trace review and logs remain under `.artifacts/recording-session-links-v1/`. A current-head hosted result remains a separate gate; the old failure is not waived or described as fixed.


At the exact PR follow-up source `19f8099`, the local owned owner-app selection passes **29 methods / one explicit render skip / zero failures**. Its three traces contain 178 native calls, all status zero. The final application detach is observed with zero mounted-volume process handles. This does not explain the original hosted failure.

Hosted run `41801997905` at that head completes with benchmark success and native failure in the **earlier core-vault step**. `NativeVaultCancellationTests.testCancelledOwnedUnlockCanImmediatelyRecoverWithHistory` fails during its uncancelled `initial-create`, before its intended cancellation boundary. The native trace records `hdiutil: create failed - Resource busy`, status 1; the underlying busy resource is unproved. Owner-addition and later steps are skipped, so this run supplies no new owner-app outcome. Do not infer timing or overlap from buffered XCTest log timestamps.

The full 10,127,696-byte job log and 19,055-byte ZIP with 11 diagnostic files are retained in `.artifacts/recording-change-awareness-v1/native-ci-19f8099-v1/`. ZIP SHA-256 `e82e800ce5ad61b78aa1fb72a1eb61964ab967bf41ec42500697a35844a0776a` matches the uploaded artifact. These are failed-run evidence; the CI binary itself was not exported. The original `c2daf5b` failed log/artifact are preserved separately. Neither failure is called fixed, reclassified as a passing run or rerun merely to obtain green checks.
