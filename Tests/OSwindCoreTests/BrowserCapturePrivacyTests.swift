import XCTest
import CoreGraphics
import CoreVideo
@testable import OSwindCore

@MainActor final class BrowserCapturePrivacyTests: XCTestCase {
    private enum Mode { case unknown, normal, privateWindow }
    @MainActor private final class World {
        var mode: Mode = .unknown
        var frameID: UInt32? = 42
        var frameRequests = 0, pixels = 0
        var flipAfterPixels = false
        let bounds = CGRect(x:22,y:52,width:300,height:200)
        let launchedAt = Date(timeIntervalSince1970:100)
        func context() -> WindowContext {
            var context = WindowContext(app:"Owned Chrome",bundle:"com.google.Chrome",pid:8123,
                title:"Authored meeting",url:"https://owned.invalid/",accessibilityText:"Authored cobalt orchid source",secure:false,bounds:bounds)
            context.processLaunchedAt = launchedAt
            let identity = BrowserProcessIdentity(pid:context.pid,bundle:context.bundle,launchedAt:launchedAt)
            switch mode {
            case .unknown:break
            case .privateWindow:context.browserPrivacy = .privateWindow(identity)
            case .normal:
                let now = BrowserPrivacyClock.now(),desktop = BrowserDesktopWindow(id:42,pid:context.pid,frame:bounds)
                context.browserPrivacy = BrowserWindowPrivacy.admit(.init(before:identity,after:identity,signatureTrusted:true,
                    sourceIDsBefore:[Data("owned-source".utf8)],sourceIDsAfter:[Data("owned-source".utf8)],modes:[.normal],
                    bounds:[bounds],visible:[true],desktopBefore:[desktop],desktopAfter:[desktop],startedAt:now,finishedAt:now))
            }
            return context
        }
        func environment() -> SnapshotCaptureEnvironment {
            var result = SnapshotCaptureEnvironment()
            result.locked = {false};result.permitted = {true};result.accessibilityPermitted = {true};result.idleSeconds = {0}
            result.context = {_ in self.context()}
            result.identityCurrent = {context,_ in context.pid == 8123 && context.bundle == "com.google.Chrome" && context.processLaunchedAt == self.launchedAt}
            result.frames = {_,context in
                self.frameRequests += 1
                return [.init(display:"owned-window",title:context.title,capture:{
                    self.pixels += 1
                    if self.flipAfterPixels {self.mode = .privateWindow}
                    let graphics = CGContext(data:nil,width:32,height:32,bitsPerComponent:8,bytesPerRow:0,
                        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                    graphics.setFillColor(CGColor(gray:1,alpha:1));graphics.fill(CGRect(x:0,y:0,width:32,height:32))
                    return graphics.makeImage()!
                },windowID:self.frameID)]
            }
            result.recognize = {_ in []};result.textCommitPermitted = {true};result.textEmbedding = {_,_ in nil}
            return result
        }
    }
    private var root: URL!,store: MemoryStore!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("oswind-owned-browser-admission-" + UUID().uuidString)
        store = try MemoryStore(root:root)
    }
    override func tearDownWithError() throws {try? store.close();try? FileManager.default.removeItem(at:root)}
    private func capture(_ world: World, text: Bool = false, strict: Bool = true) async throws -> CaptureController {
        var settings = AppSettings();settings.privacy.retainImages = false;settings.privacy.requireBrowserPrivacyProof = strict
        if text {settings.visualCaptureMode = .accessibility}
        try settings.save(root:root)
        let controller = CaptureController(store:store,embedder:LocalEmbedder(),settings:settings,snapshots:world.environment())
        await controller.captureOnce(manual:true);await controller.cancelAndWait();return controller
    }
    func testUnknownBrowserCannotRequestFramesOrReadPixels() async throws {
        let world = World(),controller = try await capture(world)
        XCTAssertEqual(world.frameRequests,0);XCTAssertEqual(world.pixels,0)
        XCTAssertEqual(controller.metrics.excluded,1);XCTAssertEqual(try store.stats(includeDiskUsage:false).count,0)
    }
    func testKnownPrivateWithoutTitleKeywordCannotReachPixelsEvenWithLegacyOptOut() async throws {
        for strict in [true,false] {
            let world = World();world.mode = .privateWindow
            let controller = try await capture(world,strict:strict)
            XCTAssertEqual(world.frameRequests,0);XCTAssertEqual(world.pixels,0);XCTAssertEqual(controller.metrics.excluded,1)
        }
        XCTAssertEqual(try store.stats(includeDiskUsage:false).count,0)
    }
    func testVerifiedNormalWindowStoresAuthoredText() async throws {
        let world = World();world.mode = .normal
        let controller = try await capture(world)
        XCTAssertEqual(world.pixels,1);XCTAssertEqual(controller.metrics.saved,1)
        XCTAssertEqual(try store.search(SearchFilter(query:"cobalt"),mode:.keyword).count,1)
    }
    func testForeignOrMissingFrameIdentityNeverInvokesPixelCallback() async throws {
        for id in ([43,nil] as [UInt32?]) {
            let world = World();world.mode = .normal;world.frameID = id
            let controller = try await capture(world)
            XCTAssertEqual(world.frameRequests,1);XCTAssertEqual(world.pixels,0);XCTAssertEqual(controller.metrics.saved,0)
        }
        XCTAssertEqual(try store.stats(includeDiskUsage:false).count,0)
    }
    func testPrivateTransitionAfterPixelReadPreventsStorage() async throws {
        let world = World();world.mode = .normal;world.flipAfterPixels = true
        let controller = try await capture(world)
        XCTAssertEqual(world.pixels,1);XCTAssertEqual(controller.metrics.saved,0)
        XCTAssertEqual(try store.stats(includeDiskUsage:false).count,0)
    }
    func testTextOnlyUnknownAndPrivateContextsNeverStoreText() async throws {
        for mode in [Mode.unknown,.privateWindow] {
            let world = World();world.mode = mode
            let controller = try await capture(world,text:true)
            XCTAssertEqual(world.frameRequests,0);XCTAssertEqual(controller.metrics.saved,0)
        }
        XCTAssertEqual(try store.stats(includeDiskUsage:false).count,0)
    }
    func testClipboardAndReplayRejectUnknownBrowserEvenWhenBrowserFlagIsMissing() async throws {
        let world = World(),context = world.context(),policy = PrivacyPolicy()
        XCTAssertThrowsError(try ClipboardTextDraft.admittedContext(context,policy:policy))
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault,16,16,kCVPixelFormatType_32BGRA,nil,&buffer),kCVReturnSuccess)
        let input = ReplayFrameInput(buffer:try XCTUnwrap(buffer),time:0,capturedAt:Date(),app:context.app,bundle:context.bundle,
            title:context.title,url:context.url,display:"owned",text:"Authored source",regions:[])
        XCTAssertNotNil(input.captureExclusion(policy:policy))
        let writer = VisualChunkRecorder(store:store,embedder:nil,gate:ReplayCommitGate(),onMemory:{_ in XCTFail("Unknown frame published")})
        try await writer.append(input,privacy:policy,interval:2);try await writer.close(commit:false)
        XCTAssertEqual(try store.stats(includeDiskUsage:false).count,0)
    }
    func testLegacyPolicyDefaultsToStrictAndExplicitChoiceRoundTrips() throws {
        let encoder = JSONEncoder();var object = try XCTUnwrap(JSONSerialization.jsonObject(with:encoder.encode(PrivacyPolicy())) as? [String:Any])
        object.removeValue(forKey:"requireBrowserPrivacyProof")
        XCTAssertTrue(try JSONDecoder().decode(PrivacyPolicy.self,from:JSONSerialization.data(withJSONObject:object)).requireBrowserPrivacyProof)
        object["requireBrowserPrivacyProof"] = false
        XCTAssertFalse(try JSONDecoder().decode(PrivacyPolicy.self,from:JSONSerialization.data(withJSONObject:object)).requireBrowserPrivacyProof)
        for malformed in (["false",NSNull()] as [Any]) {
            object["requireBrowserPrivacyProof"] = malformed
            XCTAssertThrowsError(try JSONDecoder().decode(PrivacyPolicy.self,from:JSONSerialization.data(withJSONObject:object)))
        }
    }
    func testDeclaredWebHandlersExpandOnlyLiveBrowserRecognition() {
        XCTAssertTrue(BrowserAppCapability.declaresWebBrowsing([["CFBundleURLSchemes":["HTTPS"]]]))
        XCTAssertFalse(BrowserAppCapability.declaresWebBrowsing([["CFBundleURLSchemes":["owned-notes"]]]))
        XCTAssertFalse(BrowserAppCapability.declaresWebBrowsing(nil))
        var context = World().context();context.bundle = "org.owned.unfamiliar-web-client";context.declaredBrowserRole = true
        XCTAssertTrue(context.browser);XCTAssertNotNil(context.captureExclusion(policy:PrivacyPolicy()))
    }
    func testStoredHistoryDoesNotPretendToHaveLiveWindowProof() {
        XCTAssertNil(PrivacyPolicy().exclusion(app:"com.google.Chrome",title:"Authored page",url:"https://owned.invalid/",isBrowser:true))
    }
}
