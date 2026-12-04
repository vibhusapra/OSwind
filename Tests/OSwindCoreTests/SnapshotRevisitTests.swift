import XCTest
import CoreGraphics
import AppKit
import CSQLite
@testable import OSwindCore

private final class RevisitWork:@unchecked Sendable {
    private let lock=NSLock();private var count=0
    func recognize()->[TextRegion] {lock.lock();count+=1;lock.unlock();return [.init(text:"Owned visible content",x:0,y:0,width:1,height:1)]}
    var calls:Int {lock.lock();defer {lock.unlock()};return count}
}
@MainActor private final class RevisitWorld {
    var key="window-A",locked=false,permitted=true,secure=false,idle=0.0,uptime=100.0
    var extra=""
    var maskCheck:() async throws -> Bool = {true}
    let notifications=NotificationCenter()
    var callbacks=[Memory]();let work=RevisitWork();var allDisplays=false
    var context:WindowContext {.init(app:"Owned revisit",bundle:"org.oswind.revisit",pid:8123,title:allDisplays ? "Owned focus":key,url:nil,accessibilityText:"Owned accessible "+(allDisplays ? "focus":key)+extra,secure:secure)}
    func environment()->SnapshotCaptureEnvironment {
        var e=SnapshotCaptureEnvironment();e.locked={self.locked};e.permitted={self.permitted};e.idleSeconds={self.idle};e.uptime={self.uptime};e.lowPower={false};e.thermalLimited={false};e.context={_ in self.context};e.identityCurrent={_,_ in true}
        e.schedule={interval,action in Timer(timeInterval:interval,repeats:false){_ in action()}}
        e.frames={_,_ in
            try (self.allDisplays ? ["display-A","display-B"]:[self.key]).map {key in
                let cg=try XCTUnwrap(CGContext(data:nil,width:64,height:64,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue));cg.setFillColor(CGColor(gray:key.hasSuffix("A") ? 1:0.5,alpha:1));cg.fill(CGRect(x:0,y:0,width:64,height:64));let image=try XCTUnwrap(cg.makeImage())
                var maskChecks=0
                return .init(display:key,title:key,capture:{image},includeAccessibilityText:!self.allDisplays,privacyStillMasked:{maskChecks+=1;if maskChecks==2 {return try await self.maskCheck()};return true},windowID:self.allDisplays ? nil:(key.hasSuffix("A") ? 11:12))
            }
        }
        let work=work;e.recognize={_ in work.recognize()};return e
    }
}
@MainActor final class SnapshotRevisitTests:XCTestCase {
    private func fixture(displays:Bool=false,reduced:Bool=false,long:Bool=false,images:Bool=true,provider:EmbeddingProvider = .ollama,native:Bool=false,_ body:(RevisitWorld,CaptureController,MemoryStore)async throws->Void)async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-snapshot-revisits-"+UUID().uuidString),store=try MemoryStore(root:root),w=RevisitWorld();w.allDisplays=displays;if long {w.extra=String(repeating:" Cobalt orchard release belongs to Maya.",count:150)}
        var s=AppSettings();s.allDisplays=displays;s.search.provider=provider;s.privacy.retainImages=images;s.captureInactivity=reduced ? .continueReduced:.pause;try s.save(root:root)
        let embedder=native ? LocalEmbedder():LocalEmbedder(loadModel:{XCTFail("Unused Apple model");return nil})
        let c=CaptureController(store:store,embedder:embedder,settings:s,snapshots:w.environment(),workspaceNotifications:w.notifications);c.onCapture={w.callbacks.append($0)};c.start()
        let until=SuspendingClock.now.advanced(by:.seconds(10));while w.callbacks.count<(displays ? 2:1),SuspendingClock.now<until {try await Task.sleep(for:.milliseconds(5))};XCTAssertEqual(w.callbacks.count,displays ? 2:1,c.status)
        do {try await body(w,c,store);await c.cancelAndWait();try store.close();try FileManager.default.removeItem(at:root)}catch {await c.cancelAndWait();try? store.close();try? FileManager.default.removeItem(at:root);throw error}
    }
    func testAutomaticAtoBtoAKeepsASecondVisitAsANewPointObservation()async throws {
        try await fixture {w,c,store in
            w.key="window-B";await c.captureOnce();w.key="window-A";await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,3);XCTAssertEqual(c.metrics.unchanged,0);XCTAssertEqual(try store.stats().count,3)
            XCTAssertEqual(w.callbacks.map(\.title),["window-A","window-B","window-A"])
            XCTAssertEqual(w.work.calls,2,"A revisit must not repeat OCR for identical validated content")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(at:store.root.appendingPathComponent("images"),includingPropertiesForKeys:nil).count,2)
            XCTAssertEqual(w.callbacks.first?.imagePath,w.callbacks.last?.imagePath)
            if w.callbacks.count==3 {XCTAssertNotEqual(w.callbacks[0].id,w.callbacks[2].id);XCTAssertGreaterThan(w.callbacks[2].timestamp,w.callbacks[0].timestamp)}
        }
    }
    func testSharedRevisitImageSurvivesFirstSourceDeletionAndIsErasedAfterLastReference()async throws {
        try await fixture {w,c,store in
            w.key="window-B";await c.captureOnce();w.key="window-A";await c.captureOnce()
            let first=try XCTUnwrap(w.callbacks.first),last=try XCTUnwrap(w.callbacks.last),path=try XCTUnwrap(first.imagePath),url=try XCTUnwrap(store.assetURL(path))
            XCTAssertEqual(last.imagePath,path);_=try store.delete(first.id);XCTAssertTrue(FileManager.default.fileExists(atPath:url.path));XCTAssertNotNil(try store.get(last.id))
            _=try store.delete(last.id);XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        }
    }
    func testTamperedPriorImageIsNeverReused()async throws {
        try await fixture {w,c,store in
            let original=try XCTUnwrap(w.callbacks.first),path=try XCTUnwrap(original.imagePath),url=try XCTUnwrap(store.assetURL(path))
            w.key="window-B";await c.captureOnce();try Data("Authored replacement bytes".utf8).write(to:url);w.key="window-A";await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,3);XCTAssertEqual(w.work.calls,3);XCTAssertNotEqual(w.callbacks.last?.imagePath,path)
        }
    }
    func testRevisitReusesParentAndCompletePassageIndexesWithoutModelWork()async throws {
        try await fixture {w,c,store in
            let first=try XCTUnwrap(w.callbacks.first),model="owned-revisit-vector-v1"
            _=try store.saveVectors([VectorRecord(memory:first,vector:[1,0])],modelID:model)
            _=try store.savePassages(memory:first,modelID:model,records:[])
            w.key="window-B";await c.captureOnce();w.key="window-A";await c.captureOnce()
            let last=try XCTUnwrap(w.callbacks.last)
            XCTAssertEqual(try store.semanticIndexes()[model],2)
            XCTAssertTrue(try store.passagesCurrent(last,modelID:model));XCTAssertEqual(w.work.calls,2)
        }
    }
    func testLongRevisitCopiesExactPassageVectorsAndRanges()async throws {
        try await fixture(long:true) {w,c,store in
            let first=try XCTUnwrap(w.callbacks.first),model="owned-revisit-long-v1"
            let plan=SemanticPassagePlan.make(first);XCTAssertGreaterThan(plan.count,1)
            _=try store.saveVectors([VectorRecord(memory:first,vector:[1,0,0])],modelID:model)
            let records=plan.enumerated().map {PassageVector(range:$0.element.range,vector:[Float($0.offset+1),1,0])}
            _=try store.savePassages(memory:first,modelID:model,records:records)
            w.key="window-B";await c.captureOnce();w.key="window-A";await c.captureOnce()
            let last=try XCTUnwrap(w.callbacks.last);XCTAssertTrue(try store.passagesCurrent(last,modelID:model));XCTAssertEqual(w.work.calls,2)
            try store.withRoutineDatabase {db in
                let rows=try db.statement("SELECT a.start,a.length,a.vector,b.start,b.length,b.vector FROM semantic_passages a JOIN semantic_passages b ON a.model=b.model AND a.ordinal=b.ordinal WHERE a.memory_id=? AND b.memory_id=? ORDER BY a.ordinal")
                defer {sqlite3_finalize(rows)};db.bind(rows,1,first.id);db.bind(rows,2,last.id);var count=0
                while sqlite3_step(rows)==SQLITE_ROW {
                    XCTAssertEqual(sqlite3_column_int64(rows,0),sqlite3_column_int64(rows,3));XCTAssertEqual(sqlite3_column_int64(rows,1),sqlite3_column_int64(rows,4))
                    let a=Data(bytes:try XCTUnwrap(sqlite3_column_blob(rows,2)),count:Int(sqlite3_column_bytes(rows,2))),b=Data(bytes:try XCTUnwrap(sqlite3_column_blob(rows,5)),count:Int(sqlite3_column_bytes(rows,5)))
                    XCTAssertEqual(a,b);count+=1
                }
                XCTAssertEqual(count,plan.count)
            }
        }
    }
    func testCuratedFlagsAreNotCopiedIntoANewObservation()async throws {
        try await fixture {w,c,store in
            var first=try XCTUnwrap(w.callbacks.first);first.favorite=true;first.tags=["owned-curation"];try store.insert(first)
            w.key="window-B";await c.captureOnce();w.key="window-A";await c.captureOnce()
            let last=try XCTUnwrap(w.callbacks.last);XCTAssertFalse(last.favorite);XCTAssertTrue(last.tags.isEmpty);XCTAssertEqual(w.work.calls,2)
            XCTAssertTrue(try store.get(first.id)?.favorite == true)
        }
    }
    func testActualLocalModelsPreserveRevisitVectorsAndTimeScopedRetrieval()async throws {
        guard let path=ProcessInfo.processInfo.environment["OSWIND_SNAPSHOT_REVISIT_NATIVE_OUTPUT"] else {throw XCTSkip("Explicit owned local-model revisit output required")}
        let output=URL(fileURLWithPath:path);try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        for provider in EmbeddingProvider.allCases {
            try await fixture(long:true,provider:provider,native:true) {w,c,store in
                let engine=RetrievalEngine(store:store),first=try XCTUnwrap(w.callbacks.first)
                let indexed=try await engine.index([first],configuration:c.settings.search)
                let model=try XCTUnwrap(indexed)
                w.key="window-B";await c.captureOnce();_=try await engine.index([try XCTUnwrap(w.callbacks.last)],configuration:c.settings.search)
                w.key="window-A";await c.captureOnce();let last=try XCTUnwrap(w.callbacks.last)
                XCTAssertEqual(c.metrics.saved,3);XCTAssertEqual(w.work.calls,2);XCTAssertEqual(first.imagePath,last.imagePath)
                XCTAssertTrue(try store.passagesCurrent(last,modelID:model));XCTAssertEqual(try store.semanticIndexes()[model],3)
                let scoped=try await engine.search(.init(query:"Cobalt orchard release Maya",start:last.timestamp,end:last.timestamp.addingTimeInterval(1)),mode:.semantic,configuration:c.settings.search,interpretQuery:false)
                XCTAssertEqual(scoped.modelID,model);XCTAssertTrue(scoped.warnings.isEmpty);XCTAssertEqual(scoped.hits.map { $0.memory.id },[last.id])
                try store.withRoutineDatabase {db in
                    let row=try db.statement("SELECT COALESCE(v.vector,CASE WHEN m.embedding_model=? THEN m.embedding END) FROM memories m LEFT JOIN semantic_vectors v ON v.memory_id=m.id AND v.model=? WHERE m.id=?")
                    defer {sqlite3_finalize(row)};var vectors=[Data]()
                    let expected=provider == .apple ? 512:1024
                    for id in [first.id,last.id] {
                        sqlite3_reset(row);db.bind(row,1,model);db.bind(row,2,model);db.bind(row,3,id)
                        XCTAssertEqual(sqlite3_step(row),SQLITE_ROW)
                        XCTAssertEqual(Int(sqlite3_column_bytes(row,0)),expected*4)
                        vectors.append(Data(bytes:try XCTUnwrap(sqlite3_column_blob(row,0)),count:Int(sqlite3_column_bytes(row,0))))
                    }
                    XCTAssertEqual(vectors[0],vectors[1])
                }
                let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
                try encoder.encode(w.callbacks).write(to:output.appendingPathComponent(provider.rawValue+"-sources.json"))
                try encoder.encode(scoped).write(to:output.appendingPathComponent(provider.rawValue+"-retrieval.json"))
            }
        }
    }
    func testMissingOrRevisedPriorEvidenceRequiresFreshRecognition()async throws {
        for revision in ["missing","region","path"] {
            try await fixture {w,c,store in
                var first=try XCTUnwrap(w.callbacks.first)
                if revision=="missing" {try FileManager.default.removeItem(at:try XCTUnwrap(store.assetURL(try XCTUnwrap(first.imagePath))))}
                else if revision=="region" {first.regions=[];try store.insert(first)}
                else {first.imagePath=nil;try store.insert(first)}
                w.key="window-B";await c.captureOnce();w.key="window-A";await c.captureOnce()
                XCTAssertEqual(c.metrics.saved,3,revision);XCTAssertEqual(w.work.calls,3,revision)
                XCTAssertNotEqual(w.callbacks.last?.imagePath,w.callbacks.first?.imagePath,revision)
            }
        }
    }
    func testFailedSharedAdmissionDoesNotRemoveExistingImageAndRetryReusesIt()async throws {
        try await fixture {w,c,store in
            let first=try XCTUnwrap(w.callbacks.first),path=try XCTUnwrap(first.imagePath),url=try XCTUnwrap(store.assetURL(path)),bytes=try Data(contentsOf:url)
            w.key="window-B";await c.captureOnce()
            try store.withRoutineDatabase {try $0.execute("CREATE TRIGGER owned_revisit_reject BEFORE INSERT ON memories BEGIN SELECT RAISE(ABORT,'Owned revisit admission failure'); END;")}
            w.key="window-A";await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(c.metrics.errors,1);XCTAssertEqual(try store.stats().count,2);XCTAssertEqual(try Data(contentsOf:url),bytes)
            try store.withRoutineDatabase {try $0.execute("DROP TRIGGER owned_revisit_reject")}
            await c.captureOnce();XCTAssertEqual(c.metrics.saved,3);XCTAssertEqual(w.work.calls,2);XCTAssertEqual(w.callbacks.last?.imagePath,path)
        }
    }
    func testImageChangedAfterReuseReadCannotBeAdmittedOrDeletedByFailureCleanup()async throws {
        try await fixture {w,c,store in
            let first=try XCTUnwrap(w.callbacks.first),url=try XCTUnwrap(store.assetURL(try XCTUnwrap(first.imagePath)))
            w.key="window-B";await c.captureOnce()
            let changed=Data("Owned intervening file change".utf8)
            w.maskCheck={try changed.write(to:url);return true}
            w.key="window-A";await c.captureOnce();w.maskCheck={true}
            XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(c.metrics.excluded,1);XCTAssertEqual(try store.stats().count,2);XCTAssertEqual(try Data(contentsOf:url),changed)
            await c.captureOnce();XCTAssertEqual(c.metrics.saved,3);XCTAssertEqual(w.work.calls,3)
        }
    }
    func testDeletingSourceDuringReuseReadKeepsSharedImageForNewReference()async throws {
        try await fixture {w,c,store in
            let first=try XCTUnwrap(w.callbacks.first),path=try XCTUnwrap(first.imagePath),url=try XCTUnwrap(store.assetURL(path))
            w.key="window-B";await c.captureOnce()
            w.maskCheck={_=try store.delete(first.id);return true}
            w.key="window-A";await c.captureOnce();w.maskCheck={true}
            XCTAssertEqual(c.metrics.saved,3);XCTAssertEqual(w.work.calls,2);XCTAssertNil(try store.get(first.id));XCTAssertEqual(try store.stats().count,2)
            XCTAssertEqual(w.callbacks.last?.imagePath,path);XCTAssertTrue(FileManager.default.fileExists(atPath:url.path))
            _=try store.delete(try XCTUnwrap(w.callbacks.last).id);XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        }
    }
    func testCancelledSharedAdmissionDrainsActualReadAndCannotPublishALateVisit()async throws {
        try await fixture {w,c,store in
            w.key="window-B";await c.captureOnce()
            let entered=XCTestExpectation(description:"Owned shared admission held")
            var resume:CheckedContinuation<Bool,Never>?,drained=false
            w.maskCheck={await withCheckedContinuation {resume=$0;entered.fulfill()}}
            w.key="window-A";let capture=Task {await c.captureOnce()}
            await fulfillment(of:[entered],timeout:5)
            let drain=Task {await c.cancelAndWait();drained=true}
            for _ in 0..<5 {await Task.yield()};XCTAssertFalse(drained)
            resume?.resume(returning:true);await capture.value;await drain.value
            XCTAssertTrue(drained);XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(w.callbacks.count,2);XCTAssertEqual(try store.stats().count,2)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:store.root.appendingPathComponent("images").path).count,2)
        }
    }
    func testReplacementLibraryRootIsRejectedWithAndWithoutRetainedImages()async throws {
        for images in [true,false] {
            try await fixture(images:images) {w,c,store in
                w.key="window-B";await c.captureOnce()
                let moved=store.root.appendingPathExtension("owned-moved")
                defer {try? store.close();try? FileManager.default.removeItem(at:moved)}
                w.maskCheck={
                    try FileManager.default.moveItem(at:store.root,to:moved);try FileManager.default.createDirectory(at:store.root,withIntermediateDirectories:false)
                    try Data("Owned foreign root marker".utf8).write(to:store.root.appendingPathComponent("keep"));return true
                }
                w.key="window-A";await c.captureOnce();w.maskCheck={true}
                XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(c.metrics.errors,1);XCTAssertEqual(try store.stats().count,2)
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:store.root.path),["keep"])
            }
        }
    }
    func testAppActivationInsideRequestThrottleStillBreaksVisitContinuity()async throws {
        try await fixture {w,c,store in
            w.notifications.post(name:NSWorkspace.didActivateApplicationNotification,object:nil)
            // Wait for the queued main-actor notification to execute, including
            // its one-second request throttle. No wall-clock sleep is required.
            for _ in 0..<10 {await Task.yield()}
            await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(try store.stats().count,2);XCTAssertEqual(w.work.calls,1)
        }
    }
    func testIncompleteOrCorruptPassagesAreNotMarkedCompleteOnRevisit()async throws {
        for corrupt in [false,true] {
            try await fixture(long:true) {w,c,store in
                let first=try XCTUnwrap(w.callbacks.first),model="owned-invalid-revisit-v1"
                _=try store.saveVectors([VectorRecord(memory:first,vector:[1,0])],modelID:model)
                let plan=SemanticPassagePlan.make(first)
                _=try store.savePassages(memory:first,modelID:model,records:plan.map {.init(range:$0.range,vector:[1,0])})
                try store.withRoutineDatabase {db in
                    if corrupt {try db.execute("UPDATE semantic_passages SET vector=X'0000' WHERE ordinal=1")}
                    else {try db.execute("DELETE FROM semantic_passages WHERE ordinal=1")}
                }
                w.key="window-B";await c.captureOnce();w.key="window-A";await c.captureOnce()
                let last=try XCTUnwrap(w.callbacks.last)
                XCTAssertEqual(try store.semanticIndexes()[model],2);XCTAssertFalse(try store.passagesCurrent(last,modelID:model));XCTAssertEqual(w.work.calls,2)
            }
        }
    }
    func testRepeatedVisitsPreserveOneHundredPointsWithTwoImagesAndTwoOCRCalls()async throws {
        try await fixture {w,c,store in
            let model="owned-revisit-work-v1",first=try XCTUnwrap(w.callbacks.first)
            _=try store.saveVectors([VectorRecord(memory:first,vector:[1,0])],modelID:model);_=try store.savePassages(memory:first,modelID:model,records:[])
            w.key="window-B";await c.captureOnce();let second=try XCTUnwrap(w.callbacks.last)
            _=try store.saveVectors([VectorRecord(memory:second,vector:[0,1])],modelID:model);_=try store.savePassages(memory:second,modelID:model,records:[])
            var visits=[Double](),stable=[Double]()
            for index in 2..<100 {
                w.key=index%2==0 ? "window-A":"window-B"
                let start=ProcessInfo.processInfo.systemUptime;await c.captureOnce();visits.append((ProcessInfo.processInfo.systemUptime-start)*1000)
            }
            for _ in 0..<100 {let start=ProcessInfo.processInfo.systemUptime;await c.captureOnce();stable.append((ProcessInfo.processInfo.systemUptime-start)*1000)}
            let images=try FileManager.default.contentsOfDirectory(atPath:store.root.appendingPathComponent("images").path).count
            XCTAssertEqual(c.metrics.saved,100);XCTAssertEqual(c.metrics.unchanged,100);XCTAssertEqual(w.callbacks.count,100);XCTAssertEqual(w.work.calls,2);XCTAssertEqual(images,2);XCTAssertEqual(try store.stats().count,100);XCTAssertEqual(try store.semanticIndexes()[model],100)
            XCTAssertTrue(try store.passagesCurrent(try XCTUnwrap(w.callbacks.last),modelID:model))
            if let path=ProcessInfo.processInfo.environment["OSWIND_SNAPSHOT_REVISIT_NATIVE_OUTPUT"] {
                let output=URL(fileURLWithPath:path);try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
                let result:[String:Any] = ["fixture":"authored 64x64 injected frames; synthetic two-dimensional indexes; no desktop capture or model inference","saved":c.metrics.saved,"stableSkips":c.metrics.unchanged,"ocrCalls":w.work.calls,"imageFiles":images,"indexedParents":try XCTUnwrap(store.semanticIndexes()[model]),"visitMilliseconds":visits,"stableMilliseconds":stable]
                try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("work.json"))
            }
        }
    }
    func testProtectedContextGapDoesNotHideTheNextAllowedVisit()async throws {
        try await fixture {w,c,store in
            w.secure=true;await c.captureOnce();w.secure=false;await c.captureOnce()
            XCTAssertEqual(c.metrics.excluded,1);XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(try store.stats().count,2)
        }
    }
    func testLockPermissionAndIdleRefusalsBreakObservationContinuity()async throws {
        for refusal in ["lock","permission","idle"] {
            try await fixture {w,c,store in
                if refusal=="lock" {w.locked=true}else if refusal=="permission" {w.permitted=false}else {w.idle=3600}
                await c.captureOnce();w.locked=false;w.permitted=true;w.idle=0;await c.captureOnce()
                XCTAssertEqual(c.metrics.saved,2,refusal);XCTAssertEqual(try store.stats().count,2,refusal)
            }
        }
    }
    func testDeliberateReducedCadenceSkipsPreserveTheSameVisit()async throws {
        try await fixture(reduced:true) {w,c,store in
            w.idle=3600
            await c.captureOnce();w.uptime+=30;await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,1);XCTAssertEqual(try store.stats().count,1)
        }
    }
    func testMultipleDisplayFramesRemainDeduplicatedAcrossStableCycles()async throws {
        try await fixture(displays:true) {w,c,store in
            await c.captureOnce();await c.captureOnce()
            XCTAssertEqual(c.metrics.saved,2);XCTAssertEqual(c.metrics.unchanged,4);XCTAssertEqual(w.work.calls,2);XCTAssertEqual(try store.stats().count,2)
        }
    }
}
