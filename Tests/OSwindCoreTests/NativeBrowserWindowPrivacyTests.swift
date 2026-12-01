import XCTest
import AppKit
import CoreGraphics
@testable import OSwindCore

/// Opt-in owned native checks. One authored-window canary may capture pixels;
/// no existing profiles, audio or consent prompts are used.
@MainActor final class NativeBrowserWindowPrivacyTests: XCTestCase {
    private let marker = Data("OSwind owned browser privacy fixture v1".utf8)
    private struct OwnedChrome {
        let app: NSRunningApplication
        let root: URL
        let profile: URL
        let launchedAt: Date
    }
    private func wait(_ condition: () -> Bool, seconds: Double = 3) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(Int(seconds * 1000)))
        while !condition(), ContinuousClock.now < deadline {try? await Task.sleep(for: .milliseconds(40))}
        return condition()
    }
    private func base() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["OSWIND_TEST_BROWSER_PRIVACY_ROOT"] else {
            throw XCTSkip("Explicit existing owned browser-privacy root required; no browser launched")
        }
        let root = URL(fileURLWithPath: path)
        guard root.path == path, root.standardizedFileURL.path == path, root.resolvingSymlinksInPath().path == path,
              (try? Data(contentsOf: root.appendingPathComponent("owned-browser-fixture"))) == marker else {
            throw OSwindError.invalid("Use an explicit canonical owned browser privacy root")
        }
        return root
    }
    private func save(_ value: [String: Any], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted,.sortedKeys]).write(to: url, options: .withoutOverwriting)
    }
    private func minimalEnvironment() -> [String: String] {
        ProcessInfo.processInfo.environment.filter { ["PATH","HOME","TMPDIR","LANG","__CF_USER_TEXT_ENCODING"].contains($0.key) }
    }
    private func ownedArguments(_ app: NSRunningApplication, profile: URL) throws -> Bool {
        let process = Process();process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-p",String(app.processIdentifier),"-o","command="];process.environment = minimalEnvironment()
        let output = Pipe();process.standardOutput = output;try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile();process.waitUntilExit()
        return process.terminationStatus == 0 && String(decoding: data, as: UTF8.self).contains(" --user-data-dir=" + profile.path + " ")
    }
    private func withChrome(_ name: String, privateMode: Bool,
                            body: (OwnedChrome) async throws -> Void) async throws {
        let root = try base().appendingPathComponent(name),fm = FileManager.default
        guard fm.fileExists(atPath: "/Applications/Google Chrome.app") else {throw XCTSkip("Installed signed Google Chrome required")}
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try marker.write(to: root.appendingPathComponent("owned-browser-fixture"), options: .withoutOverwriting)
        let page = root.appendingPathComponent("authored.html"),profile = root.appendingPathComponent("profile")
        try Data("<!doctype html><meta charset=utf-8><title>Owned browser fixture</title><h1>Authored cobalt orchid fixture</h1><p>No captured user content.</p>".utf8).write(to: page, options: .withoutOverwriting)
        let configuration = NSWorkspace.OpenConfiguration();configuration.createsNewApplicationInstance = true
        configuration.activates = true;configuration.environment = minimalEnvironment()
        configuration.arguments = ["--user-data-dir=" + profile.path,"--no-first-run","--no-default-browser-check",
                                   "--disable-background-networking","--disable-component-update","--disable-sync"] +
            (privateMode ? ["--incognito"] : []) + [page.absoluteString]
        let app = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/Applications/Google Chrome.app"), configuration: configuration)
        guard try ownedArguments(app, profile: profile), let launchedAt = app.launchDate else {
            throw OSwindError.invalid("LaunchServices did not return an exact owned profile process; it was not terminated")
        }
        let owned = OwnedChrome(app: app, root: root, profile: profile, launchedAt: launchedAt)
        var failure: Error?
        do {
            guard await wait({ app.isFinishedLaunching && !app.isTerminated }) else {throw OSwindError.unavailable("Owned Chrome did not finish launching")}
            let permission = NativeBrowserWindowPrivacy.permission(pid: app.processIdentifier)
            guard permission == 0 else {throw XCTSkip("Existing nonprompting Automation access unavailable (\(permission)); no new access requested")}
            try await body(owned)
        } catch {failure = error}
        _ = app.terminate()
        if !(await wait({app.isTerminated}, seconds: 8)) {
            guard try ownedArguments(app, profile: profile) else {throw OSwindError.invalid("Owned browser identity changed during cleanup")}
            _ = app.forceTerminate()
        }
        let exited = await wait({app.isTerminated}, seconds: 3)
        try save(["ownedPID":app.processIdentifier,"browserExited":exited,"onlyOwnedProfile":true,
                  "failure":failure.map {String(describing: $0)} ?? NSNull()], to: root.appendingPathComponent("lifecycle.json"))
        XCTAssertTrue(exited,"Actual owned browser must exit before qualification ends")
        if let failure {throw failure}
    }
    private func context(_ owned: OwnedChrome) throws -> (WindowContext, UInt32) {
        let rows = CGWindowListCopyWindowInfo([.optionAll,.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let row = rows.first(where: { row in
            guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == owned.app.processIdentifier,
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any] else {return false}
            return ((bounds["Width"] as? NSNumber)?.doubleValue ?? 0) > 100 && ((bounds["Height"] as? NSNumber)?.doubleValue ?? 0) > 100
        }),let bounds = row[kCGWindowBounds as String] as? [String: Any],let number = row[kCGWindowNumber as String] as? NSNumber,
              let x = bounds["X"] as? NSNumber,let y = bounds["Y"] as? NSNumber,
              let width = bounds["Width"] as? NSNumber,let height = bounds["Height"] as? NSNumber else {
            throw OSwindError.unavailable("Owned browser window geometry unavailable")
        }
        var context = WindowContext(app:"Owned Chrome",bundle:"com.google.Chrome",pid:owned.app.processIdentifier,
                                    title:"Authored cobalt orchid fixture",url:nil,accessibilityText:"",secure:false,
                                    bounds:CGRect(x:x.doubleValue,y:y.doubleValue,width:width.doubleValue,height:height.doubleValue))
        context.processLaunchedAt = owned.launchedAt
        return (context,number.uint32Value)
    }
    private func observation(_ evidence: BrowserPrivacyEvidence) -> [String: Any] {
        switch evidence {
        case .regularWindows(let proof):return ["state":"regular windows","admittedCGIDs":proof.admittedWindows.keys.sorted()]
        case .privateWindow:return ["state":"private observed"]
        case .unknown(let issue):return ["state":"unknown","reason":String(describing: issue)]
        }
    }
    private func read(_ owned: OwnedChrome, name: String, privateMode: Bool) async throws -> (WindowContext, UInt32, BrowserPrivacyEvidence) {
        var observations = [[String: Any]]()
        for attempt in 0..<4 {
            let (context,id) = try context(owned)
            let started = ContinuousClock.now
            let evidence = await Task.detached(priority:.utility) {NativeBrowserWindowPrivacy.read(context)}.value
            let elapsed = started.duration(to:.now).components
            var value = observation(evidence);value["attempt"] = attempt;value["physicalCGID"] = id
            value["elapsedMS"] = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
            observations.append(value)
            switch evidence {
            case .privateWindow where privateMode:
                try save(["observations":observations,"scope":"Owned browser metadata only; not captured pixels or production admission"], to: owned.root.appendingPathComponent(name + ".json"))
                return (context,id,evidence)
            case .regularWindows(let proof) where !privateMode:
                guard proof.permits(context, windowID:id) else {break}
                try save(["observations":observations,"scope":"Owned browser metadata and physical-window binding only"], to: owned.root.appendingPathComponent(name + ".json"))
                return (context,id,evidence)
            case .regularWindows where privateMode:
                try save(["observations":observations], to: owned.root.appendingPathComponent(name + "-unsafe.json"))
                throw OSwindError.invalid("A private fixture received regular-window authority")
            case .privateWindow where !privateMode:
                throw OSwindError.invalid("A fresh normal fixture unexpectedly reported private mode")
            default:break
            }
            if attempt < 3 {try await Task.sleep(for:.milliseconds(200))}
        }
        try save(["observations":observations,"qualificationPassed":false], to: owned.root.appendingPathComponent(name + "-unqualified.json"))
        throw OSwindError.unavailable("Owned browser did not produce the expected bound mode evidence")
    }
    func testOwnedNormalWindowMatchesPhysicalWindowAndRejectsChangedIdentity() async throws {
        _ = try base()
        guard !SessionState.locked else {throw XCTSkip("Unlocked session required for positive physical-window matching; locked geometry diagnostic is retained")}
        try await withChrome("normal",privateMode:false) {owned in
            let (context,id,evidence) = try await read(owned,name:"normal",privateMode:false)
            guard case .regularWindows(let proof) = evidence else {return XCTFail("Expected normal proof")}
            XCTAssertTrue(proof.permits(context,windowID:id));XCTAssertFalse(proof.permits(context,windowID:0))
            var changed = context;changed.processLaunchedAt = owned.launchedAt.addingTimeInterval(1)
            let rejected = await Task.detached {NativeBrowserWindowPrivacy.read(changed)}.value
            guard case .unknown = rejected else {return XCTFail("Changed process start must refuse")}
        }
    }
    func testOwnedPrivateWindowRemainsPrivateWhenHiddenAndMinimized() async throws {
        guard let control = ProcessInfo.processInfo.environment["OSWIND_TEST_BROWSER_PRIVACY_CONTROL"],
              FileManager.default.isExecutableFile(atPath:control) else {throw XCTSkip("Explicit compiled owned-window control required")}
        try await withChrome("incognito",privateMode:true) {owned in
            _ = try await read(owned,name:"private-initial",privateMode:true)
            _ = owned.app.hide();guard await wait({owned.app.isHidden}) else {throw OSwindError.unavailable("Owned app did not become hidden")}
            _ = try await read(owned,name:"private-hidden",privateMode:true)
            _ = owned.app.unhide();guard await wait({!owned.app.isHidden}) else {throw OSwindError.unavailable("Owned app did not unhide")}
            _ = owned.app.activate(options:[])
            let process = Process();process.executableURL = URL(fileURLWithPath:control)
            process.arguments = [String(owned.app.processIdentifier),owned.profile.path];process.environment = minimalEnvironment()
            let output = Pipe(),error = Pipe();process.standardOutput = output;process.standardError = error;try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile(),diagnostic = error.fileHandleForReading.readDataToEndOfFile();process.waitUntilExit()
            try data.write(to:owned.root.appendingPathComponent("minimize-control.json"),options:.withoutOverwriting)
            try diagnostic.write(to:owned.root.appendingPathComponent("minimize-control.stderr"),options:.withoutOverwriting)
            let value = try JSONSerialization.jsonObject(with:data) as? [String:Any]
            guard process.terminationStatus == 0,value?["afterMinimized"] as? Bool == true else {throw OSwindError.unavailable("Owned minimization was not observed")}
            _ = try await read(owned,name:"private-minimized",privateMode:true)
        }
    }
    func testOwnedNativeSnapshotCanaryAndPrivatePrePixelRefusal() async throws {
        _ = try base()
        guard CGPreflightScreenCaptureAccess() else {throw XCTSkip("Existing Screen Recording access required; no permission requested")}
        guard !SessionState.locked else {throw XCTSkip("Unlocked native session required; no session state overridden")}
        for privateMode in [false,true] {
            try await withChrome(privateMode ? "capture-private" : "capture-normal",privateMode:privateMode) {owned in
                let (_,id,_) = try await read(owned,name:"ready",privateMode:privateMode)
                let root = owned.root.appendingPathComponent("library"),store = try MemoryStore(root:root)
                defer {try? store.close()}
                var settings = AppSettings()
                // The authored local-file page has no HTTP URL. This explicit
                // URL-policy opt-out leaves strict native mode proof enabled.
                settings.privacy.requireBrowserContext = false
                XCTAssertTrue(settings.privacy.requireBrowserPrivacyProof)
                try settings.save(root:root)
                var environment = SnapshotCaptureEnvironment(),frameRequests = 0,pixelCalls = 0
                let nativeFrames = environment.frames
                environment.context = {_ in
                    guard let (value,currentID) = try? self.context(owned),currentID == id else {return nil}
                    var observed = value
                    let rows = CGWindowListCopyWindowInfo([.optionIncludingWindow],id) as? [[String:Any]] ?? []
                    guard let row = rows.first(where:{($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == owned.app.processIdentifier}),
                          let title = row[kCGWindowName as String] as? String else {return nil}
                    observed.title = title
                    let input = observed
                    observed.browserPrivacy = await Task.detached(priority:.utility) {NativeBrowserWindowPrivacy.read(input)}.value
                    return observed
                }
                environment.identityCurrent = {context,_ in
                    context.pid == owned.app.processIdentifier && context.bundle == "com.google.Chrome" &&
                    context.processLaunchedAt == owned.launchedAt &&
                    NativeBrowserWindowPrivacy.current(.init(pid:context.pid,bundle:context.bundle,launchedAt:owned.launchedAt))
                }
                environment.frames = {configuration,context in
                    frameRequests += 1
                    return try await nativeFrames(configuration,context).map {frame in
                        guard frame.windowID == id else {throw OSwindError.invalid("Native fixture selected a foreign physical window; no pixels requested")}
                        var wrapped = frame;let capture = frame.capture
                        wrapped.capture = {pixelCalls += 1;return try await capture()}
                        return wrapped
                    }
                }
                let controller = CaptureController(store:store,embedder:LocalEmbedder(),settings:settings,snapshots:environment)
                await controller.captureOnce(manual:true);await controller.cancelAndWait()
                let canary = try store.search(SearchFilter(query:"cobalt orchid"),mode:.keyword)
                let count = try store.stats(includeDiskUsage:false).count
                try save(["privateMode":privateMode,"ownedPID":owned.app.processIdentifier,"physicalCGID":id,
                          "frameRequests":frameRequests,"pixelCalls":pixelCalls,"saved":controller.metrics.saved,
                          "sourceCount":count,"canaryMatches":canary.count,"status":controller.status,
                          "strictModeProof":true,"URLPolicyOptOutForAuthoredFile":true,
                          "scope":"Controller + native mode source + ScreenCaptureKit + Vision + SQLite on an owned page. Context geometry/title supplied from owned CG metadata; not native AX, setup UI, sustained capture, or universal privacy acceptance."],
                         to:owned.root.appendingPathComponent("capture-result.json"))
                if privateMode {
                    XCTAssertEqual(frameRequests,0);XCTAssertEqual(pixelCalls,0)
                    XCTAssertEqual(controller.metrics.saved,0);XCTAssertEqual(count,0);XCTAssertTrue(canary.isEmpty)
                } else {
                    XCTAssertEqual(frameRequests,1);XCTAssertEqual(pixelCalls,1)
                    XCTAssertEqual(controller.metrics.saved,1);XCTAssertEqual(count,1);XCTAssertEqual(canary.count,1)
                    XCTAssertNotNil(canary.first?.memory.imagePath)
                }
            }
        }
    }

    private func measureWarm(privateMode:Bool) async throws {
            try await withChrome(privateMode ? "warm-private" : "warm-normal",privateMode:privateMode) {owned in
                let (_,id,_) = try await read(owned,name:"ready",privateMode:privateMode)
                var samples = [[String:Any]](),accepted = 0
                for index in 0..<15 {
                    let (context,currentID) = try self.context(owned)
                    guard currentID == id else {throw OSwindError.invalid("Owned warm fixture changed physical window")}
                    let start = ContinuousClock.now
                    let evidence = await Task.detached(priority:.utility) {NativeBrowserWindowPrivacy.read(context)}.value
                    let duration = start.duration(to:.now).components
                    var sample = observation(evidence)
                    sample["index"] = index
                    sample["elapsedMS"] = Double(duration.seconds)*1000 + Double(duration.attoseconds)/1e15
                    switch evidence {
                    case .privateWindow where privateMode:accepted += 1
                    case .regularWindows(let proof) where !privateMode && proof.permits(context,windowID:id):accepted += 1
                    default:break
                    }
                    samples.append(sample)
                }
                try save(["privateMode":privateMode,"samples":samples,"accepted":accepted,"observations":samples.count,
                          "scope":"Fifteen warm native metadata source reads on one owned process/window per mode. Shared-host wall time includes signer checks and IPC. No pixel/OCR, energy, sustained cadence, whole app or competitor measurement."],
                         to:owned.root.appendingPathComponent("warm-measurements.json"))
                XCTAssertEqual(accepted,samples.count,"Every warm observation must have the expected positively bound mode")
            }
    }
    func testOwnedWarmMetadataReadBudget() async throws {
        _ = try base()
        guard !SessionState.locked else {throw XCTSkip("Unlocked session required for positive normal-window warm measurements")}
        try await measureWarm(privateMode:false)
    }
    func testOwnedWarmPrivateMetadataReadBudget() async throws {
        try await measureWarm(privateMode:true)
    }
    func testActualLockedSessionRefusesBeforeContextOrPixels() async throws {
        let parent = try base()
        guard SessionState.locked else {throw XCTSkip("Actual locked-session control requires a locked session; no state overridden")}
        let store = try MemoryStore(root:parent.appendingPathComponent("locked-library"))
        defer {try? store.close()}
        let settings = AppSettings();try settings.save(root:store.root)
        var environment = SnapshotCaptureEnvironment(),reads = 0,frames = 0
        environment.context = {_ in reads += 1;XCTFail("Actual locked session reached context");return nil}
        environment.frames = {_,_ in frames += 1;XCTFail("Actual locked session reached sources");return []}
        let controller = CaptureController(store:store,embedder:LocalEmbedder(),settings:settings,snapshots:environment)
        await controller.captureOnce(manual:true)
        try save(["actualSessionLocked":SessionState.locked,"contextReads":reads,"sourceRequests":frames,
                  "saved":controller.metrics.saved,"sourceCount":try store.stats(includeDiskUsage:false).count,
                  "status":controller.status,"scope":"Actual native session state; context/source callbacks are refusal sentinels, no device or session state overridden."],
                 to:parent.appendingPathComponent("locked-result.json"))
        XCTAssertEqual(reads,0);XCTAssertEqual(frames,0);XCTAssertEqual(controller.metrics.saved,0)
        XCTAssertEqual(try store.stats(includeDiskUsage:false).count,0);XCTAssertTrue(controller.status.contains("Locked"))
        await controller.cancelAndWait()
    }

}
