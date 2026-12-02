import XCTest
import CoreGraphics
import CoreVideo
@testable import OSwindCore

private final class CaptureModelLoads:@unchecked Sendable {
    private let lock=NSLock();private var loads=0,preparations=0
    func load(){lock.lock();defer {lock.unlock()};loads+=1}
    func prepare(){lock.lock();defer {lock.unlock()};preparations+=1}
    var counts:(Int,Int){lock.lock();defer {lock.unlock()};return (loads,preparations)}
}

@MainActor final class SelectedModelCaptureTests:XCTestCase {
    private let body=String(repeating:"Cobalt orchid release ownership belongs to Maya. ",count:80)
    private var roots=[URL]()
    override func tearDownWithError()throws {for root in roots {try FileManager.default.removeItem(at:root)};roots=[]}
    private func run(textOnly:Bool,provider:EmbeddingProvider)async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-selected-capture-"+UUID().uuidString);roots.append(root)
        let store=try MemoryStore(root:root);defer {try? store.close()}
        var settings=AppSettings();settings.search.provider=provider;settings.search.indexOnLowPower=true
        settings.visualCaptureMode=textOnly ? .accessibility:.snapshots;settings.privacy.retainImages=true
        try settings.save(root:root)
        let loads=CaptureModelLoads(),embedder=LocalEmbedder(loadModel:{loads.load();return nil})
        let context=WindowContext(app:"Owned fixture",bundle:"org.oswind.owned",pid:8123,title:"Owned release",accessibilityText:body,secure:false)
        var environment=SnapshotCaptureEnvironment();environment.locked={false};environment.permitted={true};environment.accessibilityPermitted={true};environment.idleSeconds={0}
        environment.context={_ in context};environment.identityCurrent={_,_ in true};environment.textCommitPermitted={true}
        environment.textEmbedding={text,embedder in loads.prepare();return embedder.embed(text)}
        environment.recognize={_ in if textOnly {XCTFail("Text-only source ran OCR")};return []}
        var pixels=0
        environment.frames={_,_ in
            if textOnly {XCTFail("Text-only source requested pixels")}
            return [.init(display:"owned-window",title:context.title,capture:{
                pixels+=1
                let bitmap=try XCTUnwrap(CGContext(data:nil,width:32,height:32,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
                bitmap.setFillColor(CGColor(gray:1,alpha:1));bitmap.fill(CGRect(x:0,y:0,width:32,height:32));return try XCTUnwrap(bitmap.makeImage())
            })]
        }
        let capture=CaptureController(store:store,embedder:embedder,settings:settings,snapshots:environment)
        var callbacks=[Memory]();capture.onCapture={callbacks.append($0)}
        await capture.captureOnce(manual:true);await capture.cancelAndWait()
        XCTAssertEqual(capture.metrics.saved,1);XCTAssertEqual(capture.metrics.errors,0,capture.status)
        XCTAssertEqual(callbacks.count,1);XCTAssertEqual(try store.stats().count,1)
        let source=try XCTUnwrap(store.search(.init(query:"Cobalt"),mode:.keyword).first?.memory)
        XCTAssertTrue(source.text.contains(body));XCTAssertNil(source.embedding);XCTAssertNil(source.embeddingModel)
        XCTAssertEqual(pixels,textOnly ? 0:1)
        if textOnly {XCTAssertNil(source.imagePath)}else {let image=try XCTUnwrap(source.imagePath.flatMap {store.assetURL($0)});XCTAssertGreaterThan(try Data(contentsOf:image).count,0)}
        XCTAssertEqual(loads.counts.0,provider == .apple ? 1:0,"Unused Apple model loaded in \(textOnly ? "text":"snapshot") capture with \(provider)")
        XCTAssertEqual(loads.counts.1,textOnly && provider == .apple ? 1:0,"Unused Apple parent preparation")
    }
    func testSnapshotUsesSelectedSearchProviderAndRetainsOwnedImage()async throws {for provider in EmbeddingProvider.allCases {try await run(textOnly:false,provider:provider)}}
    func testTextOnlyUsesSelectedSearchProviderWithoutPixelsOrOCR()async throws {for provider in EmbeddingProvider.allCases {try await run(textOnly:true,provider:provider)}}
    func testReplayModelSwitchCommitsPendingClipAndNextWriterUsesNewProvider()async throws {
        for initial in EmbeddingProvider.allCases {
            let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-selected-replay-"+UUID().uuidString);roots.append(root)
            let store=try MemoryStore(root:root);defer {try? store.close()}
            let loads=CaptureModelLoads(),embedder=LocalEmbedder(loadModel:{loads.load();return nil})
            var configuration=AppSettings();configuration.search.provider=initial;configuration.privacy.retainImages=true
            var saved=[Memory](),failures=[String]()
            let session=ReplayCaptureSession(store:store,embedder:embedder,settings:configuration,gate:ReplayCommitGate(),onMemory:{saved.append($0)},onStatus:{_ in},onFailure:{failures.append($0)})
            let writer=try session.prepareRecorder(codec:"h264",hardwareRequired:false)
            session.settings=configuration
            let fixture=VisualRecordingTests()
            try await writer.append(fixture.input(time:0,text:"Cobalt first owned clip"),privacy:configuration.privacy,interval:1)
            XCTAssertEqual(try store.stats().count,0,"Pending clip must not publish early")
            XCTAssertThrowsError(try session.prepareRecorder(codec:"h264",hardwareRequired:false))
            configuration.search.provider=initial == .apple ? .ollama:.apple
            session.settings=configuration;await session.waitUntilStopped()
            XCTAssertEqual(saved.count,1,"Model change must commit the pending source")
            XCTAssertEqual(loads.counts.0,initial == .apple ? 1:0)
            // A late frame from the old generation cannot be admitted.
            try await writer.append(fixture.input(time:1,text:"Discarded late source"),privacy:configuration.privacy,interval:1)
            let next=try session.prepareRecorder(codec:"h264",hardwareRequired:false)
            try await next.append(fixture.input(time:2,text:"Orchid second owned clip"),privacy:configuration.privacy,interval:1)
            session.stop();await session.waitUntilStopped()
            XCTAssertEqual(loads.counts.0,1);XCTAssertEqual(saved.count,2);XCTAssertTrue(failures.isEmpty,"\(failures)")
            XCTAssertEqual(try store.stats().count,2);XCTAssertEqual(try store.search(.init(query:"Discarded"),mode:.keyword).count,0)
            for source in saved {
                let video=try XCTUnwrap(source.videoPath.flatMap {store.assetURL($0)})
                XCTAssertGreaterThan(try Data(contentsOf:video).count,0);XCTAssertNotNil(source.endTimestamp)
                XCTAssertNil(source.embedding);XCTAssertNil(source.embeddingModel)
            }
            XCTAssertThrowsError(try session.prepareRecorder(codec:"h264",hardwareRequired:false))
        }
    }
    func testReplayDiscardStillDropsPendingClipWithoutModelWork()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-selected-replay-discard-"+UUID().uuidString);roots.append(root)
        let store=try MemoryStore(root:root);defer {try? store.close()}
        let loads=CaptureModelLoads(),embedder=LocalEmbedder(loadModel:{loads.load();return nil})
        let configuration=AppSettings(),session=ReplayCaptureSession(store:store,embedder:embedder,settings:AppSettings(),gate:ReplayCommitGate(),onMemory:{_ in XCTFail("Discarded clip published")},onStatus:{_ in})
        let writer=try session.prepareRecorder(codec:"h264",hardwareRequired:false)
        try await writer.append(VisualRecordingTests().input(time:0),privacy:configuration.privacy,interval:1)
        session.stop(discard:true);await session.waitUntilStopped()
        XCTAssertEqual(try store.stats().count,0);XCTAssertEqual(loads.counts.0,0)
    }
}
