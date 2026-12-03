import XCTest
import AVFoundation
@testable import OSwindCore

@MainActor final class ReplayInactivityTests:XCTestCase {
    private var context:WindowContext {WindowContext(app:"Owned replay",bundle:"org.oswind.owned",pid:8123,title:"Owned passive view",accessibilityText:"Owned viewing evidence",secure:false)}
    func testReducedReplayPermitsInactiveContextButNeverSkipsSessionOrFreshPrivacyChecks()async throws {
        var session=true,age=3600.0,reads=0,requests=[Bool](),next=context
        let env=ReplayContextEnvironment(available:{bypass in requests.append(bypass);return session},idleSeconds:{age},identityCurrent:{_,target in target==nil},read:{target in XCTAssertNil(target);reads+=1;return next},binding:{_ in next})
        let monitor=ReplayContextMonitor(target:nil,environment:env,inactivity:.continueReduced)
        XCTAssertTrue(monitor.available);XCTAssertEqual(monitor.supervisionInterval,5)
        let allowed=await monitor.fresh(policy:PrivacyPolicy());XCTAssertNotNil(allowed);XCTAssertTrue(requests.allSatisfy {$0})
        next.secure=true;let secure=await monitor.fresh(policy:PrivacyPolicy());XCTAssertNil(secure)
        next.secure=false;next.bundle="com.apple.keychainaccess";let excluded=await monitor.fresh(policy:PrivacyPolicy());XCTAssertNil(excluded)
        let before=reads;session=false;let unavailable=await monitor.fresh(policy:PrivacyPolicy());XCTAssertNil(unavailable);XCTAssertEqual(reads,before)
        session=true;next=context
        for invalid in [Double.nan,.infinity,-Double.infinity,-1] {age=invalid;let result=await monitor.fresh(policy:PrivacyPolicy());XCTAssertNil(result);XCTAssertEqual(reads,before)}
        age=0;XCTAssertEqual(monitor.supervisionInterval,0.5)
    }
    func testDefaultReplayKeepsNativeIdleGateAndTargetedReplayKeepsOnlyItsExistingBypass()async throws {
        var inputs=[Bool](),available=true,age=3600.0
        let source=context,env=ReplayContextEnvironment(available:{bypass in inputs.append(bypass);return available && (bypass || age<=120)},idleSeconds:{age},identityCurrent:{_,_ in true},read:{_ in source})
        let ordinary=ReplayContextMonitor(target:nil,environment:env)
        XCTAssertFalse(ordinary.available);XCTAssertEqual(inputs.last,false)
        let targeted=ReplayContextMonitor(target:"org.oswind.owned",environment:env)
        age = .infinity;XCTAssertTrue(targeted.available);XCTAssertEqual(inputs.last,true)
        available=false;XCTAssertFalse(targeted.available)
    }
    func testManualUntargetedReplayBypassesOnlyInactivityAndStillReadsFreshFocusedContext()async throws {
        var session=true,targets=[String?](),bypasses=[Bool]()
        let source=context,env=ReplayContextEnvironment(available:{bypasses.append($0);return session},idleSeconds:{XCTFail("Manual replay must not depend on an input-age counter");return .infinity},identityCurrent:{_,target in target==nil},read:{target in targets.append(target);return source})
        let monitor=ReplayContextMonitor(target:nil,environment:env,manualRequest:true)
        XCTAssertEqual(monitor.supervisionInterval,0.5)
        let result=await monitor.fresh(policy:PrivacyPolicy());XCTAssertEqual(result?.title,source.title);XCTAssertEqual(targets.count,1);XCTAssertNil(targets[0]);XCTAssertTrue(bypasses.allSatisfy {$0})
        session=false;let refused=await monitor.fresh(policy:PrivacyPolicy());XCTAssertNil(refused);XCTAssertEqual(targets.count,1)
    }
    func testManualSessionDoesNotConsultInputAgeBeforeRequestingFocusedContext()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-manual-inactive-replay-"+UUID().uuidString),store=try MemoryStore(root:root),lifetime=LibraryProducerTasks()
        let polled=XCTestExpectation(description:"Manual session polled missing owned context");polled.assertForOverFulfill=false
        var targets=[String?](),bypasses=[Bool]()
        let env=ReplayContextEnvironment(available:{bypasses.append($0);return true},idleSeconds:{XCTFail("Explicit manual session used native inactivity");return .infinity},identityCurrent:{_,_ in XCTFail("No owned context to identify");return false},read:{targets.append($0);return nil})
        let session=ReplayCaptureSession(store:store,embedder:LocalEmbedder(),settings:AppSettings(),gate:ReplayCommitGate(),lifetime:lifetime,manualRequest:true,contextEnvironment:env,onMemory:{_ in XCTFail("No source in missing-context control")},onStatus:{_ in polled.fulfill()})
        session.start();await fulfillment(of:[polled],timeout:5);session.stop();await lifetime.drain()
        XCTAssertFalse(targets.isEmpty);XCTAssertTrue(targets.allSatisfy {$0==nil});XCTAssertTrue(bypasses.allSatisfy {$0});XCTAssertEqual(try store.stats().count,0)
        try store.close();try FileManager.default.removeItem(at:root)
    }
    func testNormalStopCancelsSlowSupervisorAndStillCommitsAdmittedSoftwareClip()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-replay-inactivity-"+UUID().uuidString),store=try MemoryStore(root:root),lifetime=LibraryProducerTasks()
        var s=AppSettings();s.captureInactivity = .continueReduced;s.search.provider = .ollama
        let paused=XCTestExpectation(description:"Supervisor reached owned unavailable context"),saved=XCTestExpectation(description:"Normal stop retained admitted clip")
        var memory:Memory?,failures=[String]()
        let env=ReplayContextEnvironment(available:{_ in false},idleSeconds:{3600},identityCurrent:{_,_ in XCTFail("No hardware context in owned stop test");return false},read:{_ in XCTFail("No AX in owned stop test");return nil})
        let session=ReplayCaptureSession(store:store,embedder:LocalEmbedder(),settings:s,gate:ReplayCommitGate(),lifetime:lifetime,contextEnvironment:env,onMemory:{memory=$0;saved.fulfill()},onStatus:{_ in paused.fulfill()},onFailure:{failures.append($0)})
        do {
            let writer=try session.prepareRecorder(codec:"h264",hardwareRequired:false)
            try await writer.append(VisualRecordingTests().input(time:0,text:"Owned inactive replay evidence"),privacy:s.privacy,interval:30)
            session.start();await fulfillment(of:[paused],timeout:5);session.stop()
            let joined=XCTestExpectation(description:"Slow poll cancellation joined")
            let drain=Task {await lifetime.drain();joined.fulfill()}
            await fulfillment(of:[joined,saved],timeout:2);await drain.value
            XCTAssertTrue(failures.isEmpty);let source=try XCTUnwrap(memory);XCTAssertNotNil(source.visualRecording);XCTAssertNotNil(source.videoPath);XCTAssertEqual(try store.stats().count,1)
            try store.close();try FileManager.default.removeItem(at:root)
        }catch {session.stop(discard:true);await lifetime.drain();try? store.close();try? FileManager.default.removeItem(at:root);throw error}
    }
    func testReducedReplayClockRangeProducesReadableThirtyAndFortyFiveSecondEvidence()async throws {
        for interval in [30.0,45] {
            let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-replay-idle-clock-"+UUID().uuidString),store=try MemoryStore(root:root)
            do {
                let writer=VisualChunkRecorder(store:store,codec:"h264",hardwareRequired:false)
                try await writer.append(VisualRecordingTests().input(time:0,text:"Owned slow frame"),privacy:PrivacyPolicy(),interval:interval)
                try await writer.close();XCTAssertEqual(try store.stats().count,1)
                let source=try XCTUnwrap(store.search(.init(),mode:.keyword).first?.memory),video=try XCTUnwrap(source.videoPath.flatMap {store.assetURL($0)})
                XCTAssertGreaterThan(try Data(contentsOf:video).count,0);XCTAssertEqual(source.visualRecording?.frames.count,1)
                let asset=AVURLAsset(url:video),duration=try await asset.load(.duration)
                XCTAssertEqual(duration.seconds,try XCTUnwrap(source.visualRecording?.duration),accuracy:0.1)
                let generator=AVAssetImageGenerator(asset:asset)
                for seconds in [0,interval-0.5] {
                    let image=try generator.copyCGImage(at:CMTime(seconds:seconds,preferredTimescale:600),actualTime:nil)
                    XCTAssertEqual(image.width,320);XCTAssertEqual(image.height,180)
                    var rgba=[UInt8](repeating:0,count:4)
                    rgba.withUnsafeMutableBytes {bytes in
                        let pixel=CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                        pixel.draw(image,in:CGRect(x:0,y:0,width:1,height:1))
                    }
                    XCTAssertGreaterThan(rgba[0],180,"The slow-frame interval lost its authored red pixels")
                }
                try store.close();try FileManager.default.removeItem(at:root)
            }catch {try? store.close();try? FileManager.default.removeItem(at:root);throw error}
        }
    }
}
