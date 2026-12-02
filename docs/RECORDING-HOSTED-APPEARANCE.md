# Wait for the actual hosted recording view before render readiness

The authored recording-name renderer now waits for its particular SwiftUI content to appear before checking model readiness. Workspace renders let the actual view own activation, removing the fixture's extra preactivation. Runtime app code, the normal97c8572 app package and feature acceptance states are unchanged.

The previous fixture could begin with an already-loaded model. A new hosted view still has its own appearance callback, which activates and refreshes that model. Requiring `names.loaded` alone does not observe that lifecycle boundary. This change adds a separate bounded15-second hosted-appearance wait; the existing15-second model-readiness deadline remains unchanged. Missing appearance fails and throws rather than continuing with an unmounted component.

## Executed evidence

The previous fixture passes four fresh local executions on the unchanged, frozen current full-Debug engine: two methods and14 rasters each. These passes do **not** reproduce or explain the hosted failure.

A controlled fixture preloads an actual recorded meeting and saved name, then delays mounting the actual `RecordedMeetingsView` content by50ms. Without the new appearance barrier, the readiness callback runs before that content's real `onAppear`; the new assertion fails exactly once. Restoring the barrier makes the delayed-host test and the original name/conflict/editor/draft-recovery renders pass. No product model or callback is mocked in this control. The new fixture delay and appearance observation exist only in the test file.

Debug, optimized and Thread Sanitizer qualification, actual engine manifests, logs and image checks are indexed in [the qualification receipt](../benchmarks/recording-render-appearance-v1.json). Existing14 workspace/editor rasters are compared with the previously visually inspected images; the new delayed-host raster is separately inspected. Its authored source uses the current fixture creation timestamp, so no pixel-identity claim is made for that image across builds. No general desktop screenshot, microphone, ASR or ScreenCaptureKit operation is used.

## Keep hosted history separate

At exact head72b5789, the native job succeeds: whole suite3,228 methods /3,018 passed /210 explicitly skipped /zero failed, followed by all owned APFS/package/CLI stages. Its explicitly resumed guard job also succeeds, across782 passed test-case executions and four explicit skips over multiple stages, with zero failures or sanitizer reports. This is not782 distinct tests. Remaining originally unacquired harness work is kept separate.

At exact head5115daf, the recording guard again fails the original renderer's row-count/loaded assertions at line67. The complete18,697,055-byte log is retained. The benchmark-harness job succeeds; the native job is cancelled before acquiring a runner and is explicitly resumed once. No failed executed guard job is blindly retried. Four passing local unchanged-fixture executions and the separate delayed-host control do not assign the exact cause of this hosted failure.

Original cancelled jobs have runner ID0, empty runner names, empty steps and explicit unacquired-runner/capacity annotations. Carried cancelled metadata can instead contain null runner fields; those values remain null. An initial metadata-reader assertion expecting0 for a carried job was corrected to preserve the actual null value. Private HTTP response headers and partial downloads are excluded from public evidence.

Workflow snapshots remain dated observations. A queued remaining job does not make the whole run successful, and earlier green checks do not qualify a different head. Final hosted status is recorded separately from local qualification. The original [selected-name readiness study](RECORDING-RENDER-READINESS.md) remains available with its earlier control and qualification.

This strengthens the fixture's lifecycle observation. Full-v0 capture/energy, broader permission/audio/two-Mac behavior and signed distribution remain open.
