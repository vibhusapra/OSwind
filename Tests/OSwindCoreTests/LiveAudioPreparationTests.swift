import XCTest
import Combine
@testable import OSwindCore

private final class LiveAudioPreparationBlocker:@unchecked Sendable {
    let entered=XCTestExpectation(description:"Actual audio parent embedding entered")
    private let semaphore=DispatchSemaphore(value:0),lock=NSLock()
    private var main=false
    func pause() {
        lock.lock();main=Thread.isMainThread;lock.unlock();entered.fulfill()
        _=semaphore.wait(timeout:.now()+10)
    }
    var wasMain:Bool {lock.lock();defer {lock.unlock()};return main}
    func release(){semaphore.signal()}
}
@MainActor private final class LiveAudioPreparationState {
    var locked=false,identity=true
    var context=WindowContext(app:"Owned",bundle:"org.oswind.owned",pid:8123,title:"Owned",accessibilityText:"",secure:false)
}
@MainActor private final class LiveAudioPreparationDevice:AudioSystemCapture {
    func start()async throws {}
    func stop()async throws {}
}
private struct LiveAudioPreparationSpeech:NativeSpeechBackend {
    func transcribe(file:URL,language:String)async throws->SpeechTranscript {
        .init(text:"Maya owns the cobalt orchid release.",duration:1,segments:[],model:"Owned decoder; not an ASR accuracy trial")
    }
}
@MainActor final class LiveAudioPreparationTests:XCTestCase {
    private struct Fixture {
        var root:URL,store:MemoryStore,audio:AudioController,state:LiveAudioPreparationState,blocker:LiveAudioPreparationBlocker
    }
    private func withFixture(_ body:(Fixture)async throws->Void)async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-live-audio-preparation-"+UUID().uuidString)
        try Paths.ensure(root);let store=try MemoryStore(root:root.appendingPathComponent("library")),state=LiveAudioPreparationState(),blocker=LiveAudioPreparationBlocker()
        let models=root.appendingPathComponent("owned-model");try Paths.ensure(models)
        for name in ["Preprocessor.mlmodelc","Encoder.mlmodelc","Decoder.mlmodelc","JointDecisionv3.mlmodelc"] {try Paths.ensure(models.appendingPathComponent(name))}
        try Data("{}".utf8).write(to:models.appendingPathComponent("parakeet_vocab.json"))
        var settings=AppSettings();settings.audioEnabled=false;settings.systemAudioEnabled=true;settings.speech.engine = .parakeet;settings.speech.modelDirectory=models.path;settings.retainAudio=true;settings.search.provider = .apple;settings.search.indexOnLowPower=true
        let env=AudioStartupEnvironment(locked:{state.locked},context:{state.context},identityCurrent:{_ in state.identity},privacyInterval:3600,authorizeMicrophone:{XCTFail("No microphone permission in owned test");return false},makeEngine:{throw OSwindError.unavailable("No audio hardware in owned test")},systemAvailable:{true},makeSystemCapture:{_,_ in LiveAudioPreparationDevice()},applicationLaunches:Empty().eraseToAnyPublisher())
        let audio=AudioController(store:store,embedder:LocalEmbedder(loadModel:{blocker.pause();return nil}),settings:settings,startup:env,recognizer:SpeechRecognizer(loader:{_ in LiveAudioPreparationSpeech()}))
        let fixture=Fixture(root:root,store:store,audio:audio,state:state,blocker:blocker)
        do {
            try await body(fixture);blocker.release();await audio.cancelAndWait();try store.close();try FileManager.default.removeItem(at:root)
        }catch {blocker.release();await audio.cancelAndWait();try? store.close();try? FileManager.default.removeItem(at:root);throw error}
    }
    private func begin(_ f:Fixture)async throws {
        await f.audio.start();XCTAssertTrue(f.audio.running,f.audio.status)
        f.audio.enqueue(Array(repeating:0.05,count:16000),date:Date(timeIntervalSince1970:1700000000),source:"Owned system audio")
        await fulfillment(of:[f.blocker.entered],timeout:12)
        XCTAssertFalse(f.blocker.wasMain,"Live parent preparation blocked the main actor")
        XCTAssertEqual(try f.store.stats().count,0)
    }
    private func settled(_ audio:AudioController)async throws {
        let deadline=SuspendingClock.now.advanced(by:.seconds(10))
        while audio.hasActiveWork,SuspendingClock.now<deadline {try await Task.sleep(for:.milliseconds(5))}
        XCTAssertFalse(audio.hasActiveWork,audio.status)
    }
    private func assertNoRetainedAudio(_ f:Fixture)throws {
        let directory=f.store.root.appendingPathComponent("audio")
        if FileManager.default.fileExists(atPath:directory.path) {
            let names=try FileManager.default.contentsOfDirectory(atPath:directory.path)
            XCTAssertTrue(Set(names).isSubset(of:[".staging"]),"Retained audio remains: \(names)")
            let staging=directory.appendingPathComponent(".staging")
            if names.contains(".staging") {XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:staging.path).isEmpty,"Audio workspace was not removed")}
        }
        XCTAssertEqual(try f.store.stats().count,0)
    }
    func testActualParentPreparationLeavesMainActorResponsiveAndFinishSavesExactClip()async throws {
        try await withFixture {f in
            let saved=XCTestExpectation(description:"Finished source callback");var memory:Memory?
            f.audio.onCapture={memory=$0;saved.fulfill()};try await self.begin(f)
            f.audio.finish();XCTAssertFalse(f.audio.running);XCTAssertTrue(f.audio.hasActiveWork)
            f.blocker.release();await self.fulfillment(of:[saved],timeout:10);await f.audio.cancelAndWait()
            let source=try XCTUnwrap(memory);XCTAssertEqual(source.text,"Maya owns the cobalt orchid release.");XCTAssertEqual(source.timestamp,Date(timeIntervalSince1970:1700000000));XCTAssertEqual(source.endTimestamp,source.timestamp.addingTimeInterval(1))
            XCTAssertEqual(try f.store.stats().count,1);XCTAssertEqual(f.audio.transcribed,1)
            let retained=try XCTUnwrap(source.audioPath.flatMap {f.store.assetURL($0)})
            XCTAssertEqual(try Data(contentsOf:retained),WAV.data(samples:Array(repeating:0.05,count:16000)))
        }
    }
    func testCancelledDrainStillJoinsBlockedEmbeddingBeforeReleasingClipAndStore()async throws {
        try await withFixture {f in
            try await self.begin(f);var finished=false
            let drain=Task {await f.audio.cancelAndWait();finished=true};drain.cancel()
            try await Task.sleep(for:.milliseconds(30));XCTAssertFalse(finished)
            XCTAssertThrowsError(try MediaAdmissionLease.acquire(root:f.store.root,exclusive:true,timeout:0))
            f.blocker.release();await drain.value;XCTAssertTrue(finished);try self.assertNoRetainedAudio(f)
            let lease=try MediaAdmissionLease.acquire(root:f.store.root,exclusive:true,timeout:0);lease.release()
        }
    }
    func testFreshLockSecureExclusionAndIdentityChecksRefusePreparedSource()async throws {
        for change in 0..<4 {try await withFixture {f in
            try await self.begin(f)
            switch change {
            case 0:f.state.locked=true
            case 1:f.state.context.secure=true
            case 2:f.state.context.bundle="com.apple.keychainaccess"
            default:f.state.identity=false
            }
            f.blocker.release();try await self.settled(f.audio);try self.assertNoRetainedAudio(f)
            XCTAssertEqual(f.audio.transcribed,0)
        }}
    }
    func testChangedPrivacyCancelsPreparationBeforeCopyOrInsert()async throws {
        try await withFixture {f in
            try await self.begin(f);f.audio.settings.privacy.redactSecrets.toggle();XCTAssertFalse(f.audio.running)
            f.blocker.release();await f.audio.cancelAndWait();try self.assertNoRetainedAudio(f);XCTAssertEqual(f.audio.transcribed,0)
        }
    }
    func testSearchOrRetentionDriftDropsOldPreparationButNextQueuedChunkUsesCurrentSettings()async throws {
        for retention in [false,true] {try await withFixture {f in
            let saved=XCTestExpectation(description:"Only next configured source saved");var memories=[Memory]()
            f.audio.onCapture={memories.append($0);saved.fulfill()};try await self.begin(f)
            if retention {f.audio.settings.retainAudio=false}else {f.audio.settings.search.provider = .ollama}
            XCTAssertTrue(f.audio.running)
            f.audio.enqueue(Array(repeating:0.05,count:16000),date:Date(),source:"Owned next system audio")
            f.blocker.release();await self.fulfillment(of:[saved],timeout:10);await f.audio.cancelAndWait()
            XCTAssertEqual(memories.count,1);XCTAssertEqual(try f.store.stats().count,1);XCTAssertEqual(f.audio.transcribed,1)
            XCTAssertEqual(memories.first?.app,"Owned next system audio")
            if retention {XCTAssertNil(memories.first?.audioPath)}else {XCTAssertNotNil(memories.first?.audioPath)}
        }}
    }
    func testIndependentAnswerProviderChangeKeepsCurrentPreparedSource()async throws {
        try await withFixture {f in
            let saved=XCTestExpectation(description:"Source survives independent answer-provider change")
            f.audio.onCapture={_ in saved.fulfill()};try await self.begin(f);f.audio.settings.ai.provider = .ollama
            f.blocker.release();await self.fulfillment(of:[saved],timeout:10);await f.audio.cancelAndWait();XCTAssertEqual(try f.store.stats().count,1)
        }
    }
}
