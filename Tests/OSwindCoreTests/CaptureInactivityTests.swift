import XCTest
import CoreGraphics
@testable import OSwindCore

final class CaptureInactivityPolicyTests:XCTestCase {
    func testLegacyMalformedAndUnknownSettingsKeepPausePolicy()throws {
        var original=AppSettings();original.profile = .detailed;original.privacy.excludedApps.append("org.owned.private")
        var json=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(original)) as? [String:Any])
        json.removeValue(forKey:"captureInactivity")
        let values:[Any?]=[nil,"unknown",true,42,NSNull(),["continueReduced"]]
        for value in values {
            var changed=json;changed["captureInactivity"]=value
            let decoded=try JSONDecoder().decode(AppSettings.self,from:JSONSerialization.data(withJSONObject:changed))
            XCTAssertEqual(decoded.captureInactivity,.pause);XCTAssertEqual(decoded.profile,.detailed);XCTAssertEqual(decoded.privacy,original.privacy)
        }
    }
    func testChoiceRoundTripsAndQuietRestorePreservesChoiceWithoutStartingServices()throws {
        var s=AppSettings();s.captureInactivity = .continueReduced;s.captureOnLaunch=true;s.audioEnabled=true;s.systemAudioEnabled=true;s.apiEnabled=true
        let copy=try JSONDecoder().decode(AppSettings.self,from:JSONEncoder().encode(s));XCTAssertEqual(copy,s)
        let quiet=LibraryBackup.quietSettings(copy)
        XCTAssertEqual(quiet.captureInactivity,.continueReduced);XCTAssertFalse(quiet.captureOnLaunch);XCTAssertFalse(quiet.audioEnabled);XCTAssertFalse(quiet.systemAudioEnabled);XCTAssertFalse(quiet.apiEnabled)
    }
    func testEveryProfilePreservesActiveCadenceAndUsesSlowerPowerAwareInactiveChecks()throws {
        for p in CaptureProfile.allCases {for low in [false,true] {for thermal in [false,true] {
            let factor=Double((low ? 3:1)*(thermal ? 3:1))
            for age in [0.0,119.9,120] {
                XCTAssertEqual(p.effectiveInterval(lowPower:low,thermalLimited:thermal,idleSeconds:age,inactivity:.continueReduced),p.interval*factor)
                XCTAssertEqual(p.effectiveReplayInterval(lowPower:low,thermalLimited:thermal,idleSeconds:age,inactivity:.continueReduced),p.replayInterval(lowPower:low,thermalLimited:thermal))
            }
            for age in [120.01,3600,86400] {
                XCTAssertNil(p.effectiveInterval(lowPower:low,thermalLimited:thermal,idleSeconds:age))
                XCTAssertNil(p.effectiveReplayInterval(lowPower:low,thermalLimited:thermal,idleSeconds:age))
                XCTAssertEqual(p.effectiveInterval(lowPower:low,thermalLimited:thermal,idleSeconds:age,inactivity:.continueReduced),30*factor)
                XCTAssertEqual(p.effectiveReplayInterval(lowPower:low,thermalLimited:thermal,idleSeconds:age,inactivity:.continueReduced),min(45,30*factor))
            }
        }}}
    }
    func testUnknownOrInvalidInputAgeNeverOptsIntoAutomaticCapture() {
        for age in [Double.nan,.infinity,-Double.infinity,-1] {for policy in CaptureInactivity.allCases {for profile in CaptureProfile.allCases {
            XCTAssertFalse(policy.permits(age));XCTAssertNil(profile.effectiveInterval(lowPower:false,thermalLimited:false,idleSeconds:age,inactivity:policy));XCTAssertNil(profile.effectiveReplayInterval(lowPower:false,thermalLimited:false,idleSeconds:age,inactivity:policy))
        }}}
    }
}

@MainActor private final class InactivityCaptureWorld {
    var idle=3600.0,uptime=100.0,date=Date(timeIntervalSince1970:1730611800),locked=false,permitted=true,low=false,thermal=false
    var reads=0,frames=0
    var handlers=[@Sendable ()->Void](),intervals=[Double](),timers=[Timer]()
    var readHook:(()async->WindowContext?)?
    var context=WindowContext(app:"Owned passive view",bundle:"org.oswind.owned",pid:8123,title:"Owned reading",accessibilityText:"Maya owns the passive viewing checklist.",secure:false)
    func advance(_ seconds:Double){uptime+=seconds;date.addTimeInterval(seconds)}
    func environment()->SnapshotCaptureEnvironment {
        var e=SnapshotCaptureEnvironment();e.locked={self.locked};e.permitted={self.permitted};e.accessibilityPermitted={self.permitted};e.idleSeconds={self.idle};e.uptime={self.uptime};e.now={self.date};e.lowPower={self.low};e.thermalLimited={self.thermal}
        e.schedule={interval,action in
            self.handlers.append(action);self.intervals.append(interval)
            let timer=Timer(timeInterval:interval,repeats:false) {_ in action()};self.timers.append(timer);return timer
        }
        e.context={_ in self.reads+=1;if let read=self.readHook {return await read()};return self.context}
        e.identityCurrent={_,_ in true};e.textCommitPermitted={true};e.textEmbedding={_,_ in nil}
        e.frames={_,_ in
            self.frames+=1;let shade=Double(self.frames%2)
            return [.init(display:"owned",title:"Owned reading",capture:{
                let cg=try XCTUnwrap(CGContext(data:nil,width:32,height:32,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
                cg.setFillColor(CGColor(gray:shade,alpha:1));cg.fill(CGRect(x:0,y:0,width:32,height:32));return try XCTUnwrap(cg.makeImage())
            })]
        }
        e.recognize={_ in [TextRegion(text:"Owned passive viewing evidence",x:0,y:0,width:1,height:1)]}
        return e
    }
}
@MainActor final class CaptureInactivityControllerTests:XCTestCase {
    private func withController(text:Bool=false,policy:CaptureInactivity = .continueReduced,profile:CaptureProfile = .balanced,realTimer:Bool=false,_ body:(InactivityCaptureWorld,CaptureController,MemoryStore)async throws->Void)async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-capture-inactivity-"+UUID().uuidString),store=try MemoryStore(root:root),world=InactivityCaptureWorld()
        var s=AppSettings();s.profile=profile;s.captureInactivity=policy;s.visualCaptureMode=text ? .accessibility:.snapshots;s.search.provider = .ollama;s.privacy.retainImages=false;try s.save(root:root)
        var environment=world.environment();if realTimer {environment.schedule=SnapshotCaptureEnvironment().schedule}
        let c=CaptureController(store:store,embedder:LocalEmbedder(loadModel:{XCTFail("Unused Apple model");return nil}),settings:s,snapshots:environment)
        do {try await body(world,c,store);await c.cancelAndWait();try store.close();try FileManager.default.removeItem(at:root)}
        catch {await c.cancelAndWait();try? store.close();try? FileManager.default.removeItem(at:root);throw error}
    }
    private func waitFor(_ predicate:()->Bool)async throws {
        let until=SuspendingClock.now.advanced(by:.seconds(10));while !predicate(),SuspendingClock.now<until {try await Task.sleep(for:.milliseconds(5))};XCTAssertTrue(predicate())
    }
    private func start(_ c:CaptureController)async throws {c.start();try await waitFor {c.metrics.saved==1}}
    func testRealAutomaticTimerCapturesNextOwnedFrameAndPauseInsideCallbackStopsRearming()async throws {
        try await withController(profile:.detailed,realTimer:true) {w,c,store in
            w.idle=0;let second=XCTestExpectation(description:"Real automatic timer admitted its next authored frame")
            c.onCapture={_ in if c.metrics.saved==2 {c.pause();second.fulfill()}}
            c.start();await self.fulfillment(of:[second],timeout:8)
            XCTAssertFalse(c.running);XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(w.frames,2);XCTAssertEqual(try store.stats().count,2)
        }
    }
    func testSnapshotReducedCadenceThrottlesRepeatedAutomaticAndAppSwitchRequests()async throws {
        try await withController {w,c,store in
            try await self.start(c);XCTAssertEqual(w.intervals,[30]);let reads=w.reads
            for _ in 0..<20 {await c.captureOnce()};XCTAssertEqual(w.reads,reads);XCTAssertEqual(w.frames,1)
            w.advance(29.99);await c.captureOnce();XCTAssertEqual(w.frames,1)
            w.advance(0.01);w.uptime=130;await c.captureOnce();XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(w.frames,2);XCTAssertEqual(try store.stats().count,2)
            // A deliberate capture retains its idle/cadence bypass.
            await c.captureOnce(manual:true);XCTAssertEqual(c.metrics.saved,3)
        }
    }
    func testTextReducedCadenceExtendsObservedSpanWithoutClaimingContinuousWatching()async throws {
        try await withController(text:true) {w,c,store in
            try await self.start(c);let source=try XCTUnwrap(store.search(.init(),mode:.keyword).first?.memory)
            for _ in 0..<3 {
                let reads=w.reads
                for _ in 0..<20 {await c.captureOnce()}
                XCTAssertEqual(w.reads,reads)
                w.advance(30);await c.captureOnce()
            }
            let current=try XCTUnwrap(store.get(source.id));XCTAssertEqual(current.textObservation?.samples,4);XCTAssertEqual(current.textObservation?.largestGapSeconds,30);XCTAssertEqual(current.endTimestamp,w.date);XCTAssertEqual(try store.stats().count,1);XCTAssertEqual(w.frames,0)
        }
    }
    func testInvalidClockDeferralBreaksTextContinuityRatherThanExtendingAcrossIt()async throws {
        try await withController(text:true) {w,c,store in
            try await self.start(c);w.uptime=90;await c.captureOnce();XCTAssertEqual(c.metrics.saved,1)
            w.uptime=130;w.date.addTimeInterval(30);await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(try store.stats().count,2)
        }
    }
    func testPowerAndThermalSlowInactiveSnapshotsAndActiveInputRestoresNormalAdmission()async throws {
        try await withController {w,c,_ in
            w.low=true;w.thermal=true;try await self.start(c);XCTAssertEqual(w.intervals,[270])
            w.advance(269);await c.captureOnce();XCTAssertEqual(w.frames,1)
            w.advance(1);await c.captureOnce();XCTAssertEqual(w.frames,2)
            w.idle=0;await c.captureOnce();XCTAssertEqual(w.frames,3)
        }
    }
    func testDefaultPauseAndUnknownAgesDoNotReadPixelsTextOrContext()async throws {
        for age in [3600.0,.infinity,.nan,-1] {try await withController(policy:.pause) {w,c,store in
            w.idle=age;c.start();try await self.waitFor {c.metrics.idle>0};XCTAssertEqual(w.reads,0);XCTAssertEqual(w.frames,0);XCTAssertEqual(try store.stats().count,0)
        }}
        for age in [Double.infinity,.nan,-1] {try await withController {w,c,_ in
            w.idle=age;c.start();try await self.waitFor {c.metrics.idle>0};XCTAssertEqual(w.reads,0);XCTAssertEqual(w.frames,0)
        }}
    }
    func testReducedPolicyDoesNotBypassLockPermissionSecureInputOrExclusion()async throws {
        for text in [false,true] {for change in 0..<4 {try await withController(text:text) {w,c,store in
            switch change {case 0:w.locked=true;case 1:w.permitted=false;case 2:w.context.secure=true;default:w.context.bundle="com.apple.keychainaccess"}
            c.start();await c.captureOnce();await c.cancelAndWait();XCTAssertEqual(c.metrics.saved,0);XCTAssertEqual(try store.stats().count,0);XCTAssertEqual(w.frames,0)
        }}}
    }
    func testPauseDuringTimerReadCannotRearmAStoppedController()async throws {
        try await withController(policy:.pause) {w,c,store in
            c.start();try await self.waitFor {c.metrics.idle>0};let tick=try XCTUnwrap(w.handlers.first)
            let entered=XCTestExpectation(description:"Owned scheduled context read");var resume:CheckedContinuation<WindowContext?,Never>?
            w.idle=0;w.readHook={await withCheckedContinuation {resume=$0;entered.fulfill()}}
            tick();await self.fulfillment(of:[entered],timeout:5);c.pause();resume?.resume(returning:w.context)
            await c.cancelAndWait();for _ in 0..<10 {await Task.yield()}
            XCTAssertEqual(w.handlers.count,1,"Old timer rearmed after pause");XCTAssertTrue(w.timers.allSatisfy {!$0.isValid});XCTAssertEqual(try store.stats().count,0)
        }
    }
    func testOldTimerCannotReplaceNewSettingsSchedule()async throws {
        try await withController(policy:.pause) {w,c,_ in
            c.start();try await self.waitFor {c.metrics.idle>0};let tick=try XCTUnwrap(w.handlers.first)
            let entered=XCTestExpectation(description:"Old scheduled context read");var resume:CheckedContinuation<WindowContext?,Never>?
            w.idle=0;w.readHook={await withCheckedContinuation {resume=$0;entered.fulfill()}}
            tick();await self.fulfillment(of:[entered],timeout:5);c.settings.profile = .detailed
            XCTAssertEqual(w.handlers.count,2);XCTAssertEqual(w.intervals.last,2)
            resume?.resume(returning:w.context);w.readHook=nil
            for _ in 0..<20 {await Task.yield()}
            XCTAssertEqual(w.handlers.count,2,"Old epoch replaced the new schedule")
        }
    }
    func testChangingInactivityPolicyInvalidatesAnInFlightSource()async throws {
        for text in [false,true] {try await withController(text:text) {w,c,store in
            let entered=XCTestExpectation(description:"Reduced-policy source read");var resume:CheckedContinuation<WindowContext?,Never>?
            w.readHook={await withCheckedContinuation {resume=$0;entered.fulfill()}};c.start();await self.fulfillment(of:[entered],timeout:5)
            var s=c.settings;s.captureInactivity = .pause;try s.save(root:store.root);c.settings=s
            resume?.resume(returning:w.context);await c.cancelAndWait();XCTAssertEqual(try store.stats().count,0)
        }}
    }
    func testUnsavedTextInactivityChoiceRefusesBeforeContextRead()async throws {
        try await withController(text:true,policy:.pause) {w,c,store in
            var unsaved=c.settings;unsaved.captureInactivity = .continueReduced;c.settings=unsaved
            await c.captureOnce(manual:true);XCTAssertEqual(w.reads,0);XCTAssertEqual(try store.stats().count,0);XCTAssertTrue(c.status.contains("Save the current"))
        }
    }
}
