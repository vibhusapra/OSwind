# Owner-export storage fixture isolation

The cancellation test compared every credential account while a different peer was still allowed to advance its delivery checkpoint. It now captures the public request, joins that peer, and takes the complete byte-for-byte baseline after quiescence. The original actual factory gate, cancelled worker join, busy state, no published page, store lifetime, and whole-fixture equality remain.

A new regression pauses the real peer scheduler, inserts a note into its native store, holds the owner export at its actual factory gate, resumes the peer, and observes its external checkpoint. Exactly the peer delivery account changes; neither owner account changes. It then joins the peer and checks cancellation against the new quiescent whole-fixture baseline. The existing CI whole-suite and owned APFS/Keychain peer selection already include this class; no workflow change is needed.

## What was observed

The prior `d57b991` hosted native job failed only the final global equality assertion: 3,201 methods, 2,993 passed, 207 skipped, one failed. It did not identify the changed account. Twenty fresh processes using the frozen instrumented original engine all pass, with no changed roles. This does **not** reproduce the historical failure, establish its rate, or prove its cause.

A controlled counterexample then advances the other peer's real checkpoint while owner export is held. It fails only the stale final equality after the owner joins and the store closes. The source snapshot and complete log remain. One compile failure and two unsuccessful setup probes are retained and explicitly excluded as reproductions. This demonstrates the isolation defect; the historical account and cause remain unobserved.

## Qualification

The original cancellation and new controlled regression pass in Debug, optimized and Thread Sanitizer builds. Complete peer membership Debug coverage explicitly enables owned encrypted APFS images and generated login-Keychain accounts: 20 methods, 18 passed, two rendering-only opt-ins skipped, zero failed. All four owned native variants pass. The complete executed engines, companion programs and dependency resources are frozen locally; public receipts include their hashes, not binaries or native credential traces.

These are functional checks. The native XCTest duration and Python elapsed observation disagree; no timing, power, throughput or failure-rate claim is made. Production code, dependencies, model catalog, assets and packaging inputs are unchanged. The qualified `b239710` development app remains current; no app rebuild is needed for a test-only change.

## Hosted boundary and remaining work

The earlier grouped-citation head `a4bf839` has all three jobs successful. Its initial native suite contains 3,208 unique methods: 3,001 passed, 207 skipped, zero failed. Consolidated recording selection is 203/201 passed/two skipped; browser Debug and TSan each192/191 passed/one skipped; query Debug and TSan each92 passed with no skips. Exact-head reviewers independently accept the four extracted guard logs. This is prior-head qualification, not hosted qualification of this fixture change or of the newer multipart feature.

The original hosted media-lock failure remains unexplained. Full current-head CI, normal-app permission/revocation, real uninterrupted capture and energy, physical two-Mac sync, wider RAG evaluation, Developer ID/notarization and complete-v0/top-three acceptance remain separate gates. No feature status changes.

[Qualification receipt](../benchmarks/owner-export-storage-quiescence-v1.json) · [Raw receipts](../benchmarks/owner-export-storage-quiescence-raw-v1.zip) · [Prior failed native receipt](../benchmarks/answer-guidance-experiment-hosted-v1.json)
