import XCTest
@testable import OSwindCore
@testable import OSwind

private final class IngestionModelLoads:@unchecked Sendable {
    private let lock=NSLock();private var value=0
    func load(){lock.lock();defer {lock.unlock()};value+=1}
    var count:Int {lock.lock();defer {lock.unlock()};return value}
}
@MainActor final class SelectedModelIngestionTests:XCTestCase {
    private var owned=[(URL,AppModel)]()
    override func tearDown()async throws {
        for (root,app) in owned {app.prepareForLibrarySwitch();await app.cancelExternalWorkAndWait();try app.store.close();try FileManager.default.removeItem(at:root)}
        owned=[]
    }
    private func fixture(_ provider:EmbeddingProvider)throws->(AppModel,IngestionModelLoads) {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-selected-ingestion-"+UUID().uuidString)
        try Paths.ensure(root);var settings=AppSettings();settings.search.provider=provider;settings.search.endpoint="http://127.0.0.1:1";settings.search.indexOnLowPower=true
        settings.captureOnLaunch=false;settings.automaticMaintenance=false;settings.entityAutomaticIndex=false;settings.retainAudio=true;settings.speech.engine = .parakeet;settings.speech.modelDirectory="/synthetic/authored-decoder"
        try settings.save(root:root)
        let loads=IngestionModelLoads(),apple=LocalEmbedder(loadModel:{loads.load();return nil})
        let app=try AppModel(root:root,startServices:false,localEmbedder:apple);owned.append((root,app));return(app,loads)
    }
    private func finish(_ app:AppModel)async throws {
        let deadline=ContinuousClock.now.advanced(by:.seconds(15))
        while app.hasPendingExitWork,ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(5))}
        XCTAssertFalse(app.hasPendingExitWork);try await SourceWorkTestJob.settle(app)
    }
    func testQuickNotesAndRecapsUseSelectedProviderAndKeepProvenance()async throws {
        for provider in EmbeddingProvider.allCases {for recap in [false,true] {
            let (app,loads)=try fixture(provider);try await SourceWorkTestJob.settle(app)
            if recap {
                let parent=Memory(id:"owned-parent",kind:.note,app:"Owned",text:"Maya owns the cobalt orchid release.");try app.store.insert(parent)
                app.saveAnswer(.init(text:"Maya owns the release [1].",sources:[.init(memory:parent,score:1,match:"owned")],provider:"owned",duration:0))
            }else {app.addNote("Maya owns the cobalt orchid release.")}
            try await finish(app);XCTAssertNil(app.errorMessage)
            let sources=try app.store.search(.init(kind:recap ? .summary:.note),mode:.keyword)
            XCTAssertEqual(sources.count,1);let source=try XCTUnwrap(sources.first?.memory)
            if recap {XCTAssertEqual(source.recap?.sources.map(\.id),["owned-parent"])}else {XCTAssertEqual(source.text,"Maya owns the cobalt orchid release.")}
            XCTAssertEqual(loads.count,provider == .apple ? 1:0,"Unused Apple app ingestion: \(provider), recap=\(recap)")
        }}
    }
    func testImportedAudioUsesCurrentProviderAndKeepsOwnedClip()async throws {
        for provider in EmbeddingProvider.allCases {
            let (app,loads)=try fixture(provider);try await SourceWorkTestJob.settle(app)
            let input=app.store.root.appendingPathComponent("authored.wav"),bytes=WAV.data(samples:Array(repeating:0.05,count:16000));try bytes.write(to:input)
            app.importAudioFile(input,recognizer:SpeechRecognizer(loader:{_ in AuthoredImportBackend()}));try await finish(app)
            XCTAssertFalse(app.importingAudio);XCTAssertNil(app.errorMessage)
            let source=try XCTUnwrap(app.store.search(.init(kind:.audio),mode:.keyword).first?.memory)
            XCTAssertTrue(source.text.contains("Authored local decoder fixture transcript."));XCTAssertNotNil(source.transcript)
            let retained=try XCTUnwrap(source.audioPath.flatMap {app.store.assetURL($0)});XCTAssertEqual(try Data(contentsOf:retained),bytes);XCTAssertEqual(try Data(contentsOf:input),bytes)
            XCTAssertEqual(loads.count,provider == .apple ? 1:0,"Unused Apple imported-audio model: \(provider)")
        }
    }
    func testSampleLibraryUsesSelectedProvider()async throws {
        for provider in EmbeddingProvider.allCases {
            let (app,loads)=try fixture(provider);try await SourceWorkTestJob.settle(app)
            try app.seedDemo();try await finish(app)
            XCTAssertEqual(try app.store.stats().count,6)
            XCTAssertEqual(loads.count,provider == .apple ? 1:0,"Unused Apple sample model: \(provider)")
        }
    }
    func testSavedSearchChoiceDriftRejectsAudioImportBeforeModelWork()async throws {
        let (app,loads)=try fixture(.apple);try await SourceWorkTestJob.settle(app)
        let input=app.store.root.appendingPathComponent("authored.wav"),bytes=WAV.data(samples:Array(repeating:0.05,count:16000));try bytes.write(to:input)
        app.importAudioFile(input,recognizer:SpeechRecognizer(loader:{_ in AuthoredImportBackend()}),observePhase:{phase in
            if phase == .beforeAdmission {var saved=AppSettings.load(root:input.deletingLastPathComponent());saved.search.provider = .ollama;try saved.save(root:input.deletingLastPathComponent())}
        })
        try await finish(app)
        XCTAssertEqual(try app.store.stats().count,0);XCTAssertEqual(loads.count,0)
        XCTAssertTrue(app.audioImportStatus.contains("Saved audio privacy, retention or search settings changed"),app.audioImportStatus)
        XCTAssertEqual(try Data(contentsOf:input),bytes)
    }
    func testSavedSearchChoiceDriftRejectsClipboardAndToolResultsBeforePublication()async throws {
        for clipboard in [false,true] {
            let (app,loads)=try fixture(.apple);app.showOnboarding=false
            let profile=MCPConnectionProfile(name:"Owned",command:.init(executable:"/usr/bin/false"))
            app.settings.mcpConnections=[profile];app.settings.clipboard.enabled=true
            try await SourceWorkTestJob.settle(app)
            var saved=app.settings;saved.search.provider = .ollama;try saved.save(root:app.store.root)
            do {
                if clipboard {
                    let context=WindowContext(app:"Owned",bundle:"org.oswind.owned",pid:8123,title:"Owned release",accessibilityText:"",secure:false)
                    let draft=try ClipboardTextDraft(snapshot:.init(changeCount:1,finalChangeCount:1,itemCount:1,types:["public.utf8-plain-text"],text:Data("Maya owns the cobalt orchid release.".utf8)),before:context,after:context,sessionID:UUID().uuidString.lowercased(),at:Date(),elapsedSeconds:0.1,policy:app.settings.privacy)
                    _ = try await app.saveClipboardResult(draft)
                }else {
                    let output=MCPToolOutput(tool:"owned_lookup",protocolVersion:MCPWire.modern,commandFingerprint:String(repeating:"a",count:64),toolFingerprint:String(repeating:"b",count:64),argumentsFingerprint:String(repeating:"c",count:64),resultJSON:Data("{}".utf8),text:"Maya owns the cobalt orchid release.",isError:false,completedAt:"2026-12-02T12:00:00Z")
                    _ = try await app.saveMCPResult(MCPResultSourceDraft(profile:profile,callID:UUID().uuidString.lowercased(),output:output))
                }
                XCTFail("Saved search drift admitted a collector result")
            }catch {XCTAssertTrue(error.localizedDescription.contains("search settings changed"),error.localizedDescription)}
            try await finish(app);XCTAssertEqual(try app.store.stats().count,0);XCTAssertEqual(loads.count,0)
        }
    }
}
