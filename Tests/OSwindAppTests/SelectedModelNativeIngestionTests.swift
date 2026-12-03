import XCTest
import Combine
import NaturalLanguage
import CSQLite
@testable import OSwindCore
@testable import OSwind

private final class NativeIngestionLoads:@unchecked Sendable {
    private let lock=NSLock();private var value=0
    func load()->NLEmbedding? {lock.lock();defer {lock.unlock()};value+=1;return NLEmbedding.sentenceEmbedding(for:.english)}
    var count:Int {lock.lock();defer {lock.unlock()};return value}
}
@MainActor private final class NativeIngestionAudio:AudioSystemCapture {
    func start()async throws {}
    func stop()async throws {}
}
private struct NativeIngestionSpeech:NativeSpeechBackend {
    func transcribe(file:URL,language:String)async throws->SpeechTranscript {
        guard FileManager.default.fileExists(atPath:file.path) else {throw OSwindError.invalid("Owned audio input is missing")}
        let text=String(repeating:"Maya owns the cobalt orchid release. ",count:90)
        return .init(text:text,duration:1,segments:[.init(start:0,end:1,text:text)],model:"authored decoder fixture; not ASR quality evidence")
    }
}

/// Actual local embeddings and source/index/search integration, using authored
/// ASR output and owned hardware substitutes. No physical recording is started.
@MainActor final class SelectedModelNativeIngestionTests:XCTestCase {
    private var owned=[(URL,AppModel)]()
    override func tearDown()async throws {
        for (root,app) in owned {app.prepareForLibrarySwitch();await app.cancelExternalWorkAndWait();try app.store.close();try FileManager.default.removeItem(at:root)}
        owned=[]
    }
    private func vectors(_ store:MemoryStore)throws->[[String:Any]] {
        try store.withRoutineDatabase {db in
            let statement=try db.statement("SELECT id,'legacy',embedding_model,length(embedding)/4,embedding FROM memories WHERE embedding IS NOT NULL UNION ALL SELECT memory_id,'index',model,dimension,vector FROM semantic_vectors")
            defer {sqlite3_finalize(statement)};var rows=[[String:Any]]()
            while sqlite3_step(statement)==SQLITE_ROW {
                let dimension=Int(sqlite3_column_int(statement,3)),count=Int(sqlite3_column_bytes(statement,4))
                guard dimension>0,count==dimension*4,let bytes=sqlite3_column_blob(statement,4) else {throw OSwindError.invalid("Invalid native vector storage")}
                let data=Data(bytes:bytes,count:count),vector=data.withUnsafeBytes {raw in (0..<dimension).map {raw.loadUnaligned(fromByteOffset:$0*4,as:Float.self)}}
                XCTAssertTrue(vector.allSatisfy(\.isFinite));XCTAssertEqual(vector.reduce(0.0){$0+Double($1)*Double($1)},1,accuracy:0.0001)
                func text(_ column:Int32)->String {String(cString:sqlite3_column_text(statement,column))}
                rows.append(["sourceID":text(0),"storage":text(1),"modelID":text(2),"dimension":dimension,"vector":vector])
            }
            return rows
        }
    }
    func testActualAppleAndQwenAcrossAllRemainingAppIngestionPaths()async throws {
        guard let destination=ProcessInfo.processInfo.environment["OSWIND_TEST_SELECTED_INGESTION_OUTPUT"] else {throw XCTSkip("Opt in with OSWIND_TEST_SELECTED_INGESTION_OUTPUT; requires installed Apple and Qwen models")}
        let output=URL(fileURLWithPath:destination,isDirectory:true);try FileManager.default.createDirectory(at:output,withIntermediateDirectories:false)
        guard LocalEmbedder().available else {throw OSwindError.unavailable("Installed Apple sentence model is required")}
        var cases=[[String:Any]]()
        for provider in EmbeddingProvider.allCases {for kind in ["note","long-note","recap","audio-import","live-audio","clipboard","tool","sample"] {
            let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-native-ingestion-"+UUID().uuidString);try Paths.ensure(root)
            let model=root.appendingPathComponent("owned-decoder");try Paths.ensure(model)
            for name in ["Preprocessor.mlmodelc","Encoder.mlmodelc","Decoder.mlmodelc","JointDecisionv3.mlmodelc"] {try Paths.ensure(model.appendingPathComponent(name))}
            try Data("{}".utf8).write(to:model.appendingPathComponent("parakeet_vocab.json"))
            var settings=AppSettings();settings.captureOnLaunch=false;settings.automaticMaintenance=false;settings.entityAutomaticIndex=false;settings.search.provider=provider;settings.search.indexOnLowPower=true
            settings.systemAudioEnabled=true;settings.retainAudio=true;settings.speech.engine = .parakeet;settings.speech.modelDirectory=model.path;settings.clipboard.enabled=true
            let profile=MCPConnectionProfile(name:"Owned",command:.init(executable:"/usr/bin/false"));settings.mcpConnections=[profile];try settings.save(root:root)
            let loads=NativeIngestionLoads(),apple=LocalEmbedder(loadModel:{loads.load()})
            let app=try AppModel(root:root,startServices:false,localEmbedder:apple,audioSetup:{store,embedder,settings in
                let environment=AudioStartupEnvironment(locked:{false},context:{WindowContext(app:"Owned",bundle:"org.oswind.owned",pid:8123,title:"Owned",accessibilityText:"",secure:false)},identityCurrent:{_ in true},privacyInterval:3600,authorizeMicrophone:{XCTFail("Owned fixture requested microphone access");return false},makeEngine:{throw OSwindError.unavailable("Owned fixture must not acquire hardware")},systemAvailable:{true},makeSystemCapture:{_,_ in NativeIngestionAudio()},applicationLaunches:Empty().eraseToAnyPublisher())
                return AudioController(store:store,embedder:embedder,settings:settings,startup:environment,recognizer:SpeechRecognizer(loader:{_ in NativeIngestionSpeech()}))
            });owned.append((root,app));app.showOnboarding=false;try await SourceWorkTestJob.settle(app)
            let body="Maya owns the cobalt orchid release.",long=String(repeating:body+" ",count:90),audio=root.appendingPathComponent("authored.wav"),audioBytes=WAV.data(samples:Array(repeating:0.05,count:16000));try audioBytes.write(to:audio)
            let began=ContinuousClock.now
            switch kind {
            case "note":app.addNote(body)
            case "long-note":app.addNote(long)
            case "recap":
                let parent=Memory(id:"owned-parent",kind:.note,app:"Owned",text:body);try app.store.insert(parent)
                app.saveAnswer(.init(text:long+" [1]",sources:[.init(memory:parent,score:1,match:"owned")],provider:"owned",duration:0))
            case "audio-import":app.importAudioFile(audio)
            case "live-audio":
                await app.audio.start();XCTAssertTrue(app.audio.running,app.audio.status)
                app.audio.enqueue(Array(repeating:0.05,count:16000),date:Date(),source:"Owned system audio")
                // Finish waits for the admitted segment and its passages.
                // A source row can now exist while background indexing is
                // active; cancelAndWait at that point intentionally cancels it.
                app.audio.finish()
                let end=ContinuousClock.now.advanced(by:.seconds(15))
                while app.audio.hasActiveWork,ContinuousClock.now<end {try await Task.sleep(for:.milliseconds(5))}
                XCTAssertFalse(app.audio.hasActiveWork,"Graceful live transcript finish did not complete")
                await app.audio.cancelAndWait()
            case "clipboard":
                let context=WindowContext(app:"Owned",bundle:"org.oswind.owned",pid:8123,title:"Owned release",accessibilityText:"",secure:false)
                let draft=try ClipboardTextDraft(snapshot:.init(changeCount:1,finalChangeCount:1,itemCount:1,types:["public.utf8-plain-text"],text:Data(body.utf8)),before:context,after:context,sessionID:UUID().uuidString.lowercased(),at:Date(),elapsedSeconds:0.1,policy:app.settings.privacy)
                _ = try await app.saveClipboardResult(draft)
            case "tool":
                let tool=MCPToolOutput(tool:"owned_lookup",protocolVersion:MCPWire.modern,commandFingerprint:String(repeating:"a",count:64),toolFingerprint:String(repeating:"b",count:64),argumentsFingerprint:String(repeating:"c",count:64),resultJSON:Data("{}".utf8),text:body,isError:false,completedAt:"2026-12-02T12:00:00Z")
                _ = try await app.saveMCPResult(MCPResultSourceDraft(profile:profile,callID:UUID().uuidString.lowercased(),output:tool))
            default:try app.seedDemo()
            }
            let end=ContinuousClock.now.advanced(by:.seconds(60))
            while app.hasPendingExitWork,ContinuousClock.now<end {try await Task.sleep(for:.milliseconds(5))}
            XCTAssertFalse(app.hasPendingExitWork,app.indexStatus);try await SourceWorkTestJob.settle(app);XCTAssertNil(app.errorMessage)
            let sources=try app.store.search(.init(kind:kind=="recap" ? .summary:nil),mode:.keyword).map(\.memory)
            let expected=kind=="sample" ? 6:1;XCTAssertEqual(sources.count,expected)
            let identity=try XCTUnwrap(app.store.semanticIndexes().first {provider == .apple ? $0.key==apple.modelID:$0.key.hasPrefix("ollama:qwen3-embedding:0.6b@")})
            XCTAssertEqual(identity.value,expected);XCTAssertEqual(try app.store.embeddingDimensions(modelID:identity.key),provider == .apple ? 512:1024)
            XCTAssertEqual(try app.store.passageBacklog(modelID:identity.key,filter:.init()),0)
            XCTAssertEqual(loads.count,provider == .apple ? 1:0)
            let source=try XCTUnwrap(sources.first),query=String(source.text.prefix(200))
            let found=try await RetrievalEngine(store:app.store,apple:apple).search(.init(query:query,kind:kind=="recap" ? .summary:nil),mode:.semantic,configuration:app.settings.search,interpretQuery:false)
            XCTAssertTrue(found.hits.contains {$0.id==source.id});XCTAssertTrue(found.warnings.isEmpty,"\(found.warnings)")
            if kind=="recap" {XCTAssertEqual(source.recap?.sources.map(\.id),["owned-parent"])}
            if kind=="audio-import" || kind=="live-audio" {
                XCTAssertNotNil(source.transcript);let retained=try XCTUnwrap(source.audioPath.flatMap {app.store.assetURL($0)})
                XCTAssertEqual(try Data(contentsOf:retained),audioBytes);XCTAssertEqual(try Data(contentsOf:audio),audioBytes)
            }
            let vectors=try vectors(app.store);XCTAssertTrue(vectors.allSatisfy {($0["modelID"] as? String)==identity.key})
            let duration=began.duration(to:.now).components
            let row:[String:Any]=["kind":kind,"provider":provider.rawValue,"modelID":identity.key,"dimension":provider == .apple ? 512:1024,"appleLoads":loads.count,"sources":try JSONSerialization.jsonObject(with:JSONEncoder().encode(sources)),"vectors":vectors,"retrieval":try JSONSerialization.jsonObject(with:JSONEncoder().encode(found)),"seconds":Double(duration.seconds)+Double(duration.attoseconds)/1e18]
            cases.append(row);try JSONSerialization.data(withJSONObject:row,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent(String(format:"case-%02d.json",cases.count)),options:.withoutOverwriting)
            app.prepareForLibrarySwitch();await app.cancelExternalWorkAndWait();try app.store.close();try FileManager.default.removeItem(at:root);owned.removeLast()
        }}
        XCTAssertEqual(cases.count,16)
        try JSONSerialization.data(withJSONObject:["schema":1,"cases":cases,"scope":"Actual Apple/Qwen app ingestion, parent vectors, passages, source/provenance/media and semantic self-retrieval. Authored ASR and hardware substitutes; not ASR accuracy, physical capture, answer quality or energy."],options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("result.json"),options:.withoutOverwriting)
    }
}
