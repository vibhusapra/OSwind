import XCTest
import Combine
@testable import OSwindCore

private final class AdmissionModelLoads:@unchecked Sendable {
    private let lock=NSLock();private var value=0
    func load(){lock.lock();defer {lock.unlock()};value+=1}
    var count:Int {lock.lock();defer {lock.unlock()};return value}
}

@MainActor private final class IngestionOwnedSystemAudio:AudioSystemCapture {
    var active=false
    func start()async throws {active=true}
    func stop()async throws {active=false}
}
private struct IngestionOwnedSpeech:NativeSpeechBackend {
    func transcribe(file:URL,language:String)async throws->SpeechTranscript {
        let text=String(repeating:"Maya owns the cobalt orchid release. ",count:90)
        return .init(text:text,duration:1,segments:[.init(start:0,end:1,text:text)],model:"owned decoder fixture; not ASR quality evidence")
    }
}

@MainActor final class SelectedModelLiveAudioTests:XCTestCase {
    func testLiveProducerUsesSelectedModelAndPreservesFinalTranscriptAndClip()async throws {
        for provider in EmbeddingProvider.allCases {
            let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-selected-live-audio-"+UUID().uuidString);try Paths.ensure(root)
            let models=root.appendingPathComponent("owned-model");try Paths.ensure(models)
            for name in ["Preprocessor.mlmodelc","Encoder.mlmodelc","Decoder.mlmodelc","JointDecisionv3.mlmodelc"] {try Paths.ensure(models.appendingPathComponent(name))}
            try Data("{}".utf8).write(to:models.appendingPathComponent("parakeet_vocab.json"))
            let store=try MemoryStore(root:root.appendingPathComponent("library")),loads=AdmissionModelLoads(),apple=LocalEmbedder(loadModel:{loads.load();return nil})
            var settings=AppSettings();settings.search.provider=provider;settings.systemAudioEnabled=true;settings.speech.engine = .parakeet;settings.speech.modelDirectory=models.path;settings.retainAudio=true;settings.search.indexOnLowPower=true
            let source=IngestionOwnedSystemAudio()
            let environment=AudioStartupEnvironment(locked:{false},context:{WindowContext(app:"Owned",bundle:"org.oswind.owned",pid:8123,title:"Owned",accessibilityText:"",secure:false)},identityCurrent:{_ in true},privacyInterval:3600,authorizeMicrophone:{XCTFail("Live fixture requested microphone access");return false},makeEngine:{throw OSwindError.unavailable("Owned fixture must not acquire hardware")},systemAvailable:{true},makeSystemCapture:{_,_ in source},applicationLaunches:Empty().eraseToAnyPublisher())
            let audio=AudioController(store:store,embedder:apple,settings:settings,startup:environment,recognizer:SpeechRecognizer(loader:{_ in IngestionOwnedSpeech()}))
            let saved=XCTestExpectation(description:"Actual live producer saved authored transcript");var memory:Memory?
            audio.onCapture={memory=$0;saved.fulfill()}
            await audio.start();XCTAssertTrue(audio.running,audio.status)
            audio.enqueue(Array(repeating:0.05,count:16000),date:Date(),source:"Owned system audio")
            await fulfillment(of:[saved],timeout:10);await audio.cancelAndWait()
            let admitted=try XCTUnwrap(memory);XCTAssertNotNil(admitted.transcript);XCTAssertTrue(admitted.text.contains("cobalt orchid"));XCTAssertEqual(try store.stats().count,1)
            let retained=try XCTUnwrap(admitted.audioPath.flatMap {store.assetURL($0)});XCTAssertGreaterThan(try Data(contentsOf:retained).count,44)
            XCTAssertEqual(loads.count,provider == .apple ? 1:0,"Unused Apple live-audio model: \(provider)")
            try store.close();try FileManager.default.removeItem(at:root)
        }
    }
}

final class SelectedModelAdmissionTests:XCTestCase {
    func testAudioAdmissionUsesSelectedProviderAndPreservesRetentionAndRedaction()throws {
        for provider in EmbeddingProvider.allCases {for secret in [false,true] {
            let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-selected-audio-admission-"+UUID().uuidString)
            let store=try MemoryStore(root:root.appendingPathComponent("library"));defer {try? store.close();try? FileManager.default.removeItem(at:root)}
            let input=root.appendingPathComponent("authored.wav"),bytes=WAV.data(samples:Array(repeating:0.05,count:16000));try bytes.write(to:input)
            var settings=AppSettings();settings.search.provider=provider;settings.retainAudio=true
            let text=secret ? "password=ownedSecret123":"Maya owns the cobalt orchid release."
            let transcript=SpeechTranscript(text:text,duration:1,segments:[.init(start:0,end:1,text:text)],model:"owned decoder fixture")
            let loads=AdmissionModelLoads(),apple=LocalEmbedder(loadModel:{loads.load();return nil})
            let source=try AudioAdmission.save(transcript,file:input,store:store,settings:settings,timestamp:Date(timeIntervalSince1970:1700000000),source:"Owned audio",sessionID:"owned-session",embedder:apple)
            XCTAssertEqual(try Data(contentsOf:input),bytes);XCTAssertEqual(source.audioSessionID,"owned-session");XCTAssertNotNil(source.endTimestamp)
            XCTAssertEqual(source.transcript?.model,transcript.model);XCTAssertNil(source.embedding);XCTAssertNil(source.embeddingModel)
            XCTAssertEqual(try store.stats().count,1)
            if secret {XCTAssertNil(source.audioPath);XCTAssertFalse(source.text.contains("ownedSecret123"))}
            else {let file=try XCTUnwrap(source.audioPath.flatMap {store.assetURL($0)});XCTAssertEqual(try Data(contentsOf:file),bytes);XCTAssertEqual(source.text,text)}
            XCTAssertEqual(loads.count,provider == .apple ? 1:0,"Unused Apple audio model: \(provider), secret=\(secret)")
        }}
    }
    func testCollectorAndLearnedPrivacyImportsUseSavedProvider()async throws {
        for provider in EmbeddingProvider.allCases {for learned in [false,true] {
            let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-selected-collector-"+UUID().uuidString)
            let store=try MemoryStore(root:root);defer {try? store.close();try? FileManager.default.removeItem(at:root)}
            var settings=AppSettings();settings.search.provider=provider;try settings.save(root:root)
            let snapshot=try LibrarySettingsSnapshot.capture(root:root);defer {snapshot.release()}
            let loads=AdmissionModelLoads(),apple=LocalEmbedder(loadModel:{loads.load();return nil})
            let batch=Data(#"{"format":"OSwind collector batch","version":1,"collectorID":"org.oswind.owned","records":[{"key":"cobalt","timestamp":"2026-12-02T12:00:00Z","app":"Owned","bundleID":"org.oswind.owned","title":"Owned release","text":"Maya owns the cobalt orchid release."}]}"#.utf8)
            let result:CollectorImportResult
            if learned {
                let scanner=PIIImportScanner(inspector:PIIInspector(loader:{PIIInspectorTests.Backend()}))
                do {result=try await store.importCollectorBatch(batch,embedder:apple,policy:settings.privacy,settingsSnapshot:snapshot,scanner:scanner);await scanner.shutdown()}
                catch {await scanner.shutdown();throw error}
                XCTAssertNotNil(result.learnedPrivacy)
            }else {result=try store.importCollectorBatch(batch,embedder:apple,policy:settings.privacy,settingsSnapshot:snapshot)}
            XCTAssertEqual(result.imported,1);XCTAssertEqual(result.excluded,0)
            let source=try XCTUnwrap(store.get(result.sourceIDs[0]));XCTAssertEqual(source.text,"Maya owns the cobalt orchid release.")
            XCTAssertEqual(try store.search(.init(query:"Cobalt"),mode:.keyword).map(\.id),[source.id])
            XCTAssertEqual(loads.count,provider == .apple ? 1:0,"Unused Apple collector model: \(provider), learned=\(learned)")
        }}
    }
}
