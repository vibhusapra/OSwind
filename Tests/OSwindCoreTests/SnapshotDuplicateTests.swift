import XCTest
import AppKit
import CoreText
@testable import OSwindCore

private final class DuplicateSignatureGate:@unchecked Sendable {
    private let condition=NSCondition();private var waiting=false,released=false
    var entered:Bool {condition.lock();defer {condition.unlock()};return waiting}
    func wait(){condition.lock();waiting=true;condition.broadcast();while !released {condition.wait()};condition.unlock()}
    func release(){condition.lock();released=true;condition.broadcast();condition.unlock()}
}
private final class DuplicateWork:@unchecked Sendable {
    let lock=NSLock();private var value=0
    var fail=false
    private var gate:DuplicateSignatureGate?
    func install(_ gate:DuplicateSignatureGate){lock.lock();self.gate=gate;lock.unlock()}
    func signature(_ image:CGImage,context:SnapshotDuplicateContext)throws->SnapshotDuplicateSignature? {
        lock.lock();let gate=gate;lock.unlock();gate?.wait();return try SnapshotDuplicateSignature.make(image,context:context)
    }
    func recognize()throws->[TextRegion] {lock.lock();defer {lock.unlock()};value+=1;if fail {throw OSwindError.invalid("Authored OCR failure")};return [.init(text:"Owned cobalt reading evidence",x:0,y:0,width:1,height:1)]}
    var count:Int {lock.lock();defer {lock.unlock()};return value}
}
private func duplicateImage(edit:Bool=false,width:Int=1280,height:Int=720,color:CGColor=CGColor(gray:0,alpha:1))throws->CGImage {
    let cg=try XCTUnwrap(CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
    cg.setFillColor(CGColor(gray:1,alpha:1));cg.fill(CGRect(x:0,y:0,width:width,height:height))
    if edit {cg.setFillColor(color);cg.fill(CGRect(x:200,y:200,width:32,height:8))}
    return try XCTUnwrap(cg.makeImage())
}
final class SnapshotDuplicateSignatureTests:XCTestCase {
    private var context:WindowContext {.init(app:"Owned fixture",bundle:"org.oswind.owned",pid:8123,title:"Owned reading",url:"https://example.org/first",accessibilityText:"Cobalt release is Tuesday.",secure:false)}
    private func signature(_ image:CGImage,_ c:WindowContext?=nil,title:String="Owned reading",window:UInt32?=123,ax:Bool=true)throws->SnapshotDuplicateSignature {try XCTUnwrap(SnapshotDuplicateSignature.make(image,context:.init(c ?? context,frameTitle:title,windowID:window,includeAccessibilityText:ax)))}
    func testSmallLocalAndColorEditsCannotHideInsideGlobalAverage()throws {
        let first=try duplicateImage(),second=try duplicateImage(edit:true),third=try duplicateImage(edit:true,color:CGColor(red:1,green:0,blue:0,alpha:1))
        XCTAssertLessThan(CaptureController.difference(CaptureController.fingerprint(first),CaptureController.fingerprint(second)),2,"Control must reproduce the former skip decision")
        XCTAssertLessThan(CaptureController.difference(CaptureController.fingerprint(second),CaptureController.fingerprint(third)),2)
        XCTAssertNotEqual(try signature(first),try signature(second));XCTAssertNotEqual(try signature(second),try signature(third))
        XCTAssertEqual(try signature(first),try signature(first))
    }
    func testContextAndSourceIdentityChangesInvalidateIdenticalPixels()throws {
        let image=try duplicateImage();let first=try signature(image)
        var mutations=[WindowContext]();var c=context;c.url="https://example.org/second";mutations.append(c)
        c=context;c.accessibilityText="Cobalt release is Friday.";mutations.append(c)
        c=context;c.title="Different document";mutations.append(c)
        c=context;c.pid+=1;mutations.append(c)
        c=context;c.processLaunchedAt=Date(timeIntervalSince1970:1730611800);mutations.append(c)
        c=context;c.bounds=CGRect(x:1,y:2,width:1280,height:720);mutations.append(c)
        c=context;c.bundle="org.oswind.other";mutations.append(c)
        for c in mutations {XCTAssertNotEqual(first,try signature(image,c))}
        XCTAssertNotEqual(first,try signature(image,title:"Different frame"));XCTAssertNotEqual(first,try signature(image,window:124));XCTAssertNotEqual(first,try signature(image,ax:false))
        var hidden=context;hidden.accessibilityText="Text outside the crop must not enter the digest"
        XCTAssertEqual(try signature(image,context,ax:false),try signature(image,hidden,ax:false))
    }
    func testDimensionsAndAllocationBoundsAreExplicit()throws {
        XCTAssertNotEqual(try signature(duplicateImage(width:32,height:16)),try signature(duplicateImage(width:16,height:32)))
        XCTAssertEqual(SnapshotDuplicateSignature.byteCount(width:2560,height:1440),14_745_600)
        for size in [(0,1),(-1,1),(1,0),(Int.max,2),(4097,4097),(1,Int.max)] {XCTAssertNil(SnapshotDuplicateSignature.byteCount(width:size.0,height:size.1))}
    }
    func testDeviceRGBUsesBoundSourceRowsInsteadOfNormalization()throws {
        let image=try duplicateImage()
        XCTAssertTrue(CFEqual(try XCTUnwrap(image.colorSpace),CGColorSpaceCreateDeviceRGB()))
        XCTAssertEqual(try signature(image).layout,.sourceRGB)
    }
    func testRowPaddingDoesNotCreateFalsePixelChanges()throws {
        func image(padding:Int,fill:UInt8)throws->CGImage {
            let width=32,height=16,row=width*4+padding
            var bytes=[UInt8](repeating:fill,count:row*height)
            for y in 0..<height {for x in 0..<width {for c in 0..<4 {bytes[y*row+x*4+c]=255}}}
            return try XCTUnwrap(CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:row,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),provider:try XCTUnwrap(CGDataProvider(data:Data(bytes) as CFData)),decode:nil,shouldInterpolate:false,intent:.defaultIntent))
        }
        XCTAssertEqual(try signature(image(padding:0,fill:0)),try signature(image(padding:16,fill:71)))
    }
    func testGrayscaleLayoutFallbackRetainsExactRenderedChanges()throws {
        func image(_ shade:CGFloat)throws->CGImage {
            let cg=try XCTUnwrap(CGContext(data:nil,width:32,height:32,bitsPerComponent:8,bytesPerRow:32,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue))
            cg.setFillColor(CGColor(gray:shade,alpha:1));cg.fill(CGRect(x:0,y:0,width:32,height:32));return try XCTUnwrap(cg.makeImage())
        }
        let first=try image(0.5);XCTAssertEqual(try signature(first).layout,.normalizedRGBA);XCTAssertEqual(try signature(first),try signature(first));XCTAssertNotEqual(try signature(first),try signature(image(0.6)))
    }
    func testBoundedSignatureWorkObservation()async throws {
        guard let output=ProcessInfo.processInfo.environment["OSWIND_SNAPSHOT_DUPLICATE_WORK_OUTPUT"] else {throw XCTSkip("Explicit owned signature-work output required")}
        var results=[[String:Double]]()
        for (width,height) in [(1440,900),(2560,1440)] {
            let first=try duplicateImage(width:width,height:height),second=try duplicateImage(edit:true,width:width,height:height),binding=SnapshotDuplicateContext(context,frameTitle:"Owned reading",windowID:123,includeAccessibilityText:true)
            let row=try await Task.detached(priority:.utility) {() throws -> [String:Double] in
                var exact=[Double](),legacy=[Double]()
                let baseline=try XCTUnwrap(SnapshotDuplicateSignature.make(first,context:binding))
                for n in 0..<15 {
                    let start=DispatchTime.now().uptimeNanoseconds
                    let next=try XCTUnwrap(SnapshotDuplicateSignature.make(first,context:binding))
                    let end=DispatchTime.now().uptimeNanoseconds
                    XCTAssertEqual(next,baseline)
                    let oldStart=DispatchTime.now().uptimeNanoseconds
                    let old=CaptureController.fingerprint(first)
                    let oldEnd=DispatchTime.now().uptimeNanoseconds
                    XCTAssertEqual(old.count,576)
                    if n>=3 {exact.append(Double(end-start)/1e6);legacy.append(Double(oldEnd-oldStart)/1e6)}
                }
                XCTAssertNotEqual(baseline,try SnapshotDuplicateSignature.make(second,context:binding))
                func median(_ v:[Double])->Double {let v=v.sorted();return (v[5]+v[6])/2}
                return ["width":Double(width),"height":Double(height),"scratchBytes":Double(width*height*4),"samples":12,"sourceRGB":baseline.layout == .sourceRGB ? 1:0,"exactMedianMS":median(exact),"exactP95MS":exact.sorted()[11],"legacyMedianMS":median(legacy),"legacyP95MS":legacy.sorted()[11],"legacyEditDifference":CaptureController.difference(CaptureController.fingerprint(first),CaptureController.fingerprint(second))]
            }.value
            XCTAssertTrue(row.values.allSatisfy {$0.isFinite && $0>=0});results.append(row)
        }
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];try encoder.encode(results).write(to:URL(fileURLWithPath:output),options:.withoutOverwriting)
    }
    func testCacheIsBoundedAndRecentUsePreservesTheRightEntry()throws {
        let signature=try signature(duplicateImage());let m=Memory(app:"Owned",bundleID:"org.oswind",title:"Owned",text:"Cobalt")
        var cache=SnapshotDuplicateCache()
        for i in 0..<64 {cache.remember("window-\(i)",signature:signature,memory:m)}
        XCTAssertEqual(cache.count,64);XCTAssertNotNil(cache.match("window-0",signature:signature))
        cache.remember("window-64",signature:signature,memory:m)
        XCTAssertEqual(cache.count,64);XCTAssertNil(cache.match("window-1",signature:signature));XCTAssertNotNil(cache.match("window-0",signature:signature))
        cache.remember("window-0",signature:nil,memory:m);XCTAssertEqual(cache.count,63);XCTAssertNil(cache.match("window-0",signature:signature))
        cache.removeAll();XCTAssertEqual(cache.count,0)
    }
}
@MainActor private final class DuplicateCaptureWorld {
    var context=WindowContext(app:"Owned fixture",bundle:"org.oswind.owned",pid:8123,title:"Owned reading",url:"https://example.org/first",accessibilityText:"Cobalt release is Tuesday.",secure:false)
    var image:CGImage;var pixels=0,callbacks=[Memory]();var masked=true;let work=DuplicateWork()
    init()throws {image=try duplicateImage()}
    func environment()->SnapshotCaptureEnvironment {
        var e=SnapshotCaptureEnvironment();e.locked={false};e.permitted={true};e.idleSeconds={0};e.lowPower={false};e.thermalLimited={false}
        e.context={_ in self.context};e.identityCurrent={_,_ in true};e.schedule={interval,action in Timer(timeInterval:interval,repeats:false){_ in action()}}
        e.frames={_,_ in [.init(display:"owned-window",title:self.context.title,capture:{self.pixels+=1;return self.image},privacyStillMasked:{self.masked},windowID:123)]}
        let work=work;e.duplicateSignature={try work.signature($0,context:$1)};e.recognize={_ in try work.recognize()};return e
    }
}
@MainActor final class SnapshotDuplicateCaptureTests:XCTestCase {
    private func fixture(image:CGImage?=nil,nativeOCR:Bool=false,_ body:(DuplicateCaptureWorld,CaptureController,MemoryStore)async throws->Void)async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-snapshot-duplicates-"+UUID().uuidString);let store=try MemoryStore(root:root),w=try DuplicateCaptureWorld()
        if let image {w.image=image};if nativeOCR {w.context.accessibilityText=""}
        var environment=w.environment();if nativeOCR {environment.recognize=SnapshotCaptureEnvironment().recognize}
        var s=AppSettings();s.search.provider = .ollama;s.privacy.retainImages=false;try s.save(root:root)
        let c=CaptureController(store:store,embedder:LocalEmbedder(loadModel:{XCTFail("Duplicate fixture must not load unused Apple model");return nil}),settings:s,snapshots:environment);c.onCapture={w.callbacks.append($0)}
        c.start();let until=SuspendingClock.now.advanced(by:.seconds(10));while w.callbacks.isEmpty,SuspendingClock.now<until {try await Task.sleep(for:.milliseconds(5))};XCTAssertEqual(w.callbacks.count,1,c.status)
        do {try await body(w,c,store);await c.cancelAndWait();try store.close();try FileManager.default.removeItem(at:root)}catch {await c.cancelAndWait();try? store.close();try? FileManager.default.removeItem(at:root);throw error}
    }
    func testIdenticalAutomaticFramesAvoidOCRAndNewSources()async throws {
        try await fixture {w,c,store in
            for _ in 0..<5 {await c.captureOnce()}
            XCTAssertEqual(w.pixels,6);XCTAssertEqual(w.work.count,1);XCTAssertEqual(c.metrics.unchanged,5);XCTAssertEqual(c.metrics.saved,1);XCTAssertEqual(try store.stats().count,1);XCTAssertEqual(w.callbacks.count,1)
        }
    }
    func testSmallPixelEditIsSavedEvenWithIdenticalAccessibleContext()async throws {
        try await fixture {w,c,store in
            w.image=try duplicateImage(edit:true);await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(c.metrics.unchanged,0);XCTAssertEqual(w.work.count,2);XCTAssertEqual(try store.stats().count,2)
        }
    }
    func testURLAccessibleTextAndWindowTitleAreNotSuppressedByIdenticalPixels()async throws {
        try await fixture {w,c,store in
            w.context.url="https://example.org/second";await c.captureOnce()
            w.context.accessibilityText="Cobalt release is Friday.";await c.captureOnce()
            w.context.title="Second document";await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,4);XCTAssertEqual(c.metrics.unchanged,0);XCTAssertEqual(w.work.count,4)
            XCTAssertEqual(w.callbacks.last?.title,"Second document");XCTAssertTrue(w.callbacks.last?.text.contains("Friday") == true);XCTAssertEqual(try store.stats().count,4)
        }
    }
    func testDeletingCachedSourceAllowsFreshObservation()async throws {
        try await fixture {w,c,store in
            let old=try XCTUnwrap(w.callbacks.first);_=try store.delete(old.id);await c.captureOnce()
            XCTAssertNil(try store.get(old.id));XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(c.metrics.unchanged,0);XCTAssertEqual(try store.stats().count,1);XCTAssertNotEqual(w.callbacks.last?.id,old.id)
        }
    }
    func testRevisedCachedSourceDoesNotSuppressFreshVisibleEvidence()async throws {
        try await fixture {w,c,store in
            var revised=try XCTUnwrap(w.callbacks.first);revised.text="Authored corrected source text";try store.insert(revised)
            await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(c.metrics.unchanged,0);XCTAssertEqual(w.work.count,2)
            XCTAssertEqual(try store.get(revised.id)?.text,revised.text);XCTAssertEqual(try store.stats().count,2)
        }
    }
    func testManualCaptureBypassesDuplicationAndUpdatesAutomaticBaseline()async throws {
        try await fixture {w,c,store in
            await c.captureOnce(manual:true);await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(c.metrics.unchanged,1);XCTAssertEqual(w.work.count,2);XCTAssertEqual(try store.stats().count,2)
        }
    }
    func testPrivacyRefusalPrecedesDuplicateDecision()async throws {
        try await fixture {w,c,store in
            w.masked=false;await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,1);XCTAssertEqual(c.metrics.unchanged,0);XCTAssertEqual(c.metrics.excluded,1);XCTAssertEqual(w.work.count,1);XCTAssertEqual(try store.stats().count,1)
        }
    }
    func testPauseCancelsSignatureAndDrainWaitsForItsActualReturn()async throws {
        try await fixture {w,c,store in
            let gate=DuplicateSignatureGate();w.work.install(gate);defer {gate.release()}
            let capture=Task {await c.captureOnce()}
            let until=SuspendingClock.now.advanced(by:.seconds(10));while !gate.entered,SuspendingClock.now<until {try await Task.sleep(for:.milliseconds(5))};XCTAssertTrue(gate.entered)
            c.pause();var drained=false;let drain=Task {await c.cancelAndWait();drained=true}
            try await Task.sleep(for:.milliseconds(30));XCTAssertFalse(drained,"Canceled hash still owns its producer")
            gate.release();await capture.value;await drain.value
            XCTAssertTrue(drained);XCTAssertEqual(w.work.count,1);XCTAssertEqual(c.metrics.saved,1);XCTAssertEqual(w.callbacks.count,1);XCTAssertEqual(try store.stats().count,1)
        }
    }
    func testNativeVisionRetainsSmallChangedWordWithoutAccessibilityFallback()async throws {
        func image(_ word:String)throws->CGImage {
            let cg=try XCTUnwrap(CGContext(data:nil,width:1280,height:720,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            cg.setFillColor(CGColor(gray:1,alpha:1));cg.fill(CGRect(x:0,y:0,width:1280,height:720))
            let line=CTLineCreateWithAttributedString(NSAttributedString(string:"Cobalt orchard release is \(word).",attributes:[.font:NSFont.systemFont(ofSize:28),.foregroundColor:NSColor.black]))
            cg.textPosition=CGPoint(x:100,y:340);CTLineDraw(line,cg);return try XCTUnwrap(cg.makeImage())
        }
        let first=try image("Tuesday"),second=try image("Friday")
        let formerDifference=CaptureController.difference(CaptureController.fingerprint(first),CaptureController.fingerprint(second))
        XCTAssertLessThan(formerDifference,2,"Must reproduce an edit the former policy suppressed")
        try await fixture(image:first,nativeOCR:true) {w,c,store in
            w.image=second;await c.captureOnce();await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(c.metrics.unchanged,1);XCTAssertEqual(try store.stats().count,2)
            XCTAssertTrue(w.callbacks.first?.text.lowercased().contains("tuesday") == true)
            XCTAssertTrue(w.callbacks.last?.text.lowercased().contains("friday") == true)
            if let path=ProcessInfo.processInfo.environment["OSWIND_SNAPSHOT_DUPLICATE_NATIVE_OUTPUT"] {
                let root=URL(fileURLWithPath:path);try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
                for (name,img) in [("tuesday",first),("friday",second)] {try XCTUnwrap(NSBitmapImageRep(cgImage:img).representation(using:.png,properties:[:])).write(to:root.appendingPathComponent(name+".png"))}
                let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
                try encoder.encode(w.callbacks).write(to:root.appendingPathComponent("sources.json"))
                try encoder.encode(["formerGlobalDifference":formerDifference,"saved":Double(c.metrics.saved),"unchanged":Double(c.metrics.unchanged)]).write(to:root.appendingPathComponent("result.json"))
            }
        }
    }
    func testFailedRecognitionDoesNotAdvanceDuplicateBaseline()async throws {
        try await fixture {w,c,store in
            w.image=try duplicateImage(edit:true);w.work.fail=true;await c.captureOnce();XCTAssertEqual(c.metrics.saved,1);XCTAssertEqual(c.metrics.errors,1)
            w.work.fail=false;await c.captureOnce();XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(c.metrics.unchanged,0);XCTAssertEqual(w.work.count,3);XCTAssertEqual(try store.stats().count,2)
        }
    }
}
