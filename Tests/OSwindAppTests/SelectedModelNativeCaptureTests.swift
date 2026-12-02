import XCTest
import AppKit
import CoreText
import NaturalLanguage
@testable import OSwindCore
@testable import OSwind

private final class NativeCaptureLoads:@unchecked Sendable {
    private let lock=NSLock();private var loads=0
    func load()->NLEmbedding? {lock.lock();defer {lock.unlock()};loads+=1;return NLEmbedding.sentenceEmbedding(for:.english)}
    var count:Int {lock.lock();defer {lock.unlock()};return loads}
}

/// Explicit local-model qualification. Inputs are authored; no desktop, AX,
/// microphone, model download or foreground application is used by this test.
@MainActor final class SelectedModelNativeCaptureTests:XCTestCase {
    private var owned:[(URL,AppModel)]=[]
    override func tearDown()async throws {
        for (root,app) in owned {app.prepareForLibrarySwitch();await app.cancelExternalWorkAndWait();try app.store.close();try FileManager.default.removeItem(at:root)}
        owned=[]
    }
    func testRealAppleAndQwenCaptureThroughAutomaticIndexAndSemanticSearch()async throws {
        let env=ProcessInfo.processInfo.environment
        guard let destination=env["OSWIND_TEST_SELECTED_CAPTURE_OUTPUT"] else {throw XCTSkip("Opt in with OSWIND_TEST_SELECTED_CAPTURE_OUTPUT; requires installed Apple and Qwen models")}
        let output=URL(fileURLWithPath:destination,isDirectory:true)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:false)
        guard LocalEmbedder().available else {throw OSwindError.unavailable("Installed Apple sentence model required for qualification")}
        let bitmap=try XCTUnwrap(CGContext(data:nil,width:960,height:240,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(gray:1,alpha:1));bitmap.fill(CGRect(x:0,y:0,width:960,height:240))
        let line=CTLineCreateWithAttributedString(NSAttributedString(string:"Maya owns the cobalt orchid release.",attributes:[.font:CTFontCreateWithName("Helvetica" as CFString,32,nil),.foregroundColor:CGColor(gray:0,alpha:1)]))
        bitmap.textPosition=CGPoint(x:28,y:120);CTLineDraw(line,bitmap);let image=try XCTUnwrap(bitmap.makeImage())
        var rows=[[String:Any]]()
        for textOnly in [false,true] {for initial in EmbeddingProvider.allCases {for variant in ["short","long","switch"] {
            let selected:EmbeddingProvider=variant == "switch" ? (initial == .apple ? .ollama:.apple):initial
            let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-native-selected-capture-"+UUID().uuidString)
            var settings=AppSettings();settings.captureOnLaunch=false;settings.automaticMaintenance=false;settings.entityAutomaticIndex=false;settings.search.indexOnLowPower=true;settings.search.provider=initial
            settings.visualCaptureMode=textOnly ? .accessibility:.snapshots
            try Paths.ensure(root);try settings.save(root:root)
            let loads=NativeCaptureLoads(),apple=LocalEmbedder(loadModel:{loads.load()})
            let source=variant == "long" ? String(repeating:"Maya owns the cobalt orchid release. ",count:100):"Maya owns the cobalt orchid release."
            let context=WindowContext(app:"Owned native fixture",bundle:"org.oswind.owned",pid:8123,title:"Owned release",accessibilityText:source,secure:false)
            var change:(()->Void)?,reads=0,pixels=0
            var environment=SnapshotCaptureEnvironment();environment.locked={false};environment.permitted={true};environment.accessibilityPermitted={true};environment.idleSeconds={0};environment.textCommitPermitted={true}
            environment.context={_ in reads+=1;if textOnly && reads==1 {change?()};return context};environment.identityCurrent={_,_ in true}
            environment.frames={_,_ in [.init(display:"owned-window",title:context.title,capture:{pixels+=1;return image})]}
            // Snapshot plan is frozen immediately before OCR. The following
            // context check switches the provider while its worker completes.
            if !textOnly {environment.context={_ in reads+=1;if reads==5 {change?()};return context}}
            let app=try AppModel(root:root,startServices:false,localEmbedder:apple,captureSetup:{store,embedder,settings in CaptureController(store:store,embedder:embedder,settings:settings,snapshots:environment)})
            owned.append((root,app));try await SourceWorkTestJob.settle(app)
            if variant == "switch" {change={app.settings.search.provider=selected}}
            let started=ContinuousClock.now
            await app.capture.captureOnce(manual:true)
            let refusedTextSettingsChange=textOnly && variant == "switch"
            if refusedTextSettingsChange {
                XCTAssertEqual(app.capture.metrics.saved,0);XCTAssertEqual(try app.store.stats().count,0)
                XCTAssertTrue(app.capture.status.contains("Saved settings changed"),app.capture.status)
                change=nil;await app.capture.captureOnce(manual:true)
            }
            let captureSeconds=started.duration(to:.now).components
            XCTAssertEqual(app.capture.metrics.saved,1,app.capture.status);XCTAssertEqual(app.capture.metrics.errors,refusedTextSettingsChange ? 1:0,app.capture.status)
            XCTAssertEqual(pixels,textOnly ? 0:1);XCTAssertEqual(app.settings.search.provider,selected)
            let deadline=ContinuousClock.now.advanced(by:.seconds(60))
            while app.hasPendingExitWork,ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(10))}
            XCTAssertFalse(app.hasPendingExitWork,"Automatic indexing did not finish: \(app.indexStatus)")
            let model=try XCTUnwrap(app.store.semanticIndexes().first {selected == .apple ? $0.key==apple.modelID:$0.key.hasPrefix("ollama:qwen3-embedding:0.6b@")})
            XCTAssertEqual(model.value,1);let dimension=try XCTUnwrap(app.store.embeddingDimensions(modelID:model.key));XCTAssertEqual(dimension,selected == .apple ? 512:1024)
            let memory=try XCTUnwrap(app.store.search(.init(query:"Cobalt"),mode:.keyword).first?.memory)
            XCTAssertTrue(memory.text.contains(source));XCTAssertEqual(try app.store.stats().count,1)
            XCTAssertEqual(loads.count,initial == .apple || selected == .apple ? 1:0)
            if textOnly {XCTAssertNil(memory.imagePath)}else {XCTAssertNotNil(memory.imagePath);XCTAssertTrue(memory.text.contains("Maya owns the cobalt orchid release."))}
            let result=try await RetrievalEngine(store:app.store,apple:apple).search(.init(query:"Who owns the cobalt orchid release?"),mode:.semantic,configuration:app.settings.search)
            XCTAssertEqual(result.hits.map(\.id),[memory.id]);XCTAssertTrue(result.warnings.isEmpty,"\(result.warnings)")
            rows.append(["mode":textOnly ? "accessibility":"snapshot","initialProvider":initial.rawValue,"selectedProvider":selected.rawValue,"variant":variant,"refusedTextSettingsChange":refusedTextSettingsChange,"modelID":model.key,"dimension":dimension,"appleLoads":loads.count,"source":["id":memory.id,"text":memory.text,"contentHash":memory.contentHash,"imagePath":memory.imagePath ?? ""],"captureSeconds":Double(captureSeconds.seconds)+Double(captureSeconds.attoseconds)/1e18,"status":app.indexStatus])
            try JSONSerialization.data(withJSONObject:rows.last!,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent(String(format:"case-%02d.json",rows.count)),options:.withoutOverwriting)
            // Release model/data owners after each case instead of accumulating
            // live model stores throughout the matrix.
            change=nil;app.prepareForLibrarySwitch();await app.cancelExternalWorkAndWait();try app.store.close();try FileManager.default.removeItem(at:root);owned.removeLast()
        }}}
        XCTAssertEqual(rows.count,12)
        let receipt:[String:Any]=["schema":1,"scope":"Authored inputs through actual capture, AppModel callback, selected automatic indexing and semantic retrieval. Real Vision/Apple/Ollama inference; no physical capture or energy claim.","cases":rows]
        try JSONSerialization.data(withJSONObject:receipt,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("result.json"),options:.withoutOverwriting)
    }
}
