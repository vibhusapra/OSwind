# Verified browser privacy (in development)

Live capture requires fresh browser-window evidence by default. A missing permission, unsupported browser, changed process/window geometry, ambiguous window match, malformed response, timeout or cancellation cannot grant capture. Existing settings without the new key migrate to verification on; malformed explicit values are refused. Turning verification off permits unverified contexts subject to the other exclusion rules. A positively observed private Chrome window still vetoes that process.

Google Chrome is the first native adapter. OSwind validates the running code against Chrome's public signing requirement, process ID, bundle ID and launch date. Bounded, nonprompting Apple Events request only source window identifiers, modes, visibility and bounds. Source identifiers are Chrome session identifiers, not CG window numbers. Separate before/after Core Graphics inventories bind known normal sources to physical window IDs by exact geometry and cardinality. Unmatched helper windows grant no authority. A verified private mode anywhere in that process suppresses it, including the owned hidden and minimized cases tested here. Results are ephemeral and never become stored/imported permission evidence.

Source reads allow at most 64 scriptable windows, 256 owned physical windows and half a second. Normal proof expires after two seconds and is checked against the specific physical capture window. Fresh observations surround asynchronous snapshot and replay work. Clipboard, accessible-text and audio admission use the same live exclusion helper. Application URL-handler declarations can expand live browser recognition; they cannot grant proof or cause per-row queries of historical data.

The Privacy panel has a verification switch, explicit Chrome setup action and Automation settings link. Unattended capture never asks for Automation access or launches a browser. The setup action alone may request access. Existing URL/domain, protected-field, app/title, lock/pause and media-admission rules still apply. Full-display capture continues masking browser applications.

## Scope and remaining work

- Chrome is the only source adapter. Other recognized browsers are skipped by the default verification setting; explicit opt-out retains the less restrictive behavior.
- Metadata, AX and pixels are separate observations, not an atomic snapshot. A state transition between checks remains possible. Unknown browser AX metadata may be read transiently before admission refuses it.
- This is process-scoped suppression, not a global guarantee that any private browser window on any process silences all desktop audio. Background process audio, microphone content and external copied text need separate source-specific controls.
- Existing parent-process Automation access during an owned native test does not establish access for the packaged OSwind application. Normal setup/denial/revocation/relaunch need their own app checks.
- Localized and multi-profile/multi-window transitions, secondary displays/spaces, browser updates, Safari/Firefox/Edge/Brave/Arc/Orion adapters, sustained energy and availability remain open. Unsupported detection must stay conservative as capabilities are added.
- Feature F045 remains partial. These checks establish no full v0 parity, universal private-window guarantee or competitor ranking.

## Source context

The pinned [Chromium window implementation](https://github.com/chromium/chromium/blob/de0a54568b00fd91d909f2507cfc928f22b8923a/chrome/browser/ui/cocoa/applescript/window_applescript.mm) supplies the source mode and session-identifier semantics. Installed Chrome observations are separate runtime evidence. Screenpipe's [background-incognito capture fix](https://github.com/screenpipe/screenpipe/pull/6260) was merged August 21, 2026; its earlier focused-window bug is not presented as a current unfixed competitor defect.

## December 1 qualification

Runtime `31b44d0` has a whole Debug run of **3,182 defined / 2,979 passed / 203 skipped / zero failures**. Focused capture selections each have **192 defined / 191 passed / one skipped / zero failures** in Debug, optimized and Thread Sanitizer, with zero race reports. Four native condition methods added afterward were run separately against unchanged production inputs; this is not a whole 3,186-method execution claim.

Current native Debug and TSan each have **six defined / three passed / three skipped / zero failures**. Actual locked-session refusal reaches neither context nor pixels. Private, hidden and minimized owned Chrome windows are detected. Fifteen warm private-mode reads all succeed: median **71.887 ms**, nearest-rank p95 **79.186 ms** on this shared Mac; this is metadata wall time, not power or whole-capture latency. Positive normal-window proof and native capture remain skipped in the locked session. A separate owned diagnostic shows Chrome's stored bounds and WindowServer's bounds differ; the exact-match refusal is retained.

The original integration run (30 failing methods) and first current native run (two normal-mode failures, one pass, one skip) remain in the raw archive. Earlier compile attempts are retained too. Older fixtures now provide fresh production-matcher proof and explicit frame identity; strict policy was not weakened. The later normal positive checks state their real unlocked-session precondition. Historical earlier native normal-mode success is not promoted to current full capture acceptance.

The fresh normal development app matches its own three canonical executable code sections, passes strict ad-hoc signing, exact authored-note-ID keyword search and every-file ZIP/signature round trip. It is not notarized. [Qualification](../benchmarks/browser-private-proof-v1.json) · [Raw evidence](../benchmarks/browser-private-proof-raw-v1.zip). [Light settings](../assets/browser-privacy-light.png) · [Dark settings](../assets/browser-privacy-dark.png) are actual own Debug sample renders; visible controls were inspected, without setup interaction or normal-app acceptance.

To run software controls, use the `browser-privacy` CI job or its exact filter. The independent log reviewer rejects empty, truncated, duplicate, wrong-scope and failed results. Native checks require an explicit canonical owned root carrying the `OSwind owned browser privacy fixture v1` marker and an explicitly compiled `Tests/Fixtures/BrowserWindowControl.swift` helper. Set `OSWIND_TEST_BROWSER_PRIVACY_ROOT` and `OSWIND_TEST_BROWSER_PRIVACY_CONTROL`, then run `swift test --filter NativeBrowserWindowPrivacyTests`. Existing permissions only; no prompt or existing browser profile is used.
