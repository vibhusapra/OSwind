import XCTest
@testable import OSwindCore
@testable import OSwind

private final class ImportEmbeddingLoads:@unchecked Sendable {
    private let lock=NSLock();private var count=0
    func load() {lock.lock();defer {lock.unlock()};count+=1}
    var value:Int {lock.lock();defer {lock.unlock()};return count}
}

@MainActor final class SelectedModelImportTests:XCTestCase {
    private var owned=[(URL,AppModel)]()
    override func tearDown()async throws {
        for (root,app) in owned {
            app.prepareForLibrarySwitch();await app.cancelExternalWorkAndWait();try app.store.close()
            try FileManager.default.removeItem(at:root)
        }
        owned.removeAll()
    }
    func testChangedSavedSearchChoiceRefusesImportBeforeModelWork()async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-import-choice-"+UUID().uuidString)
        try Paths.ensure(root)
        var config=AppSettings();config.search.provider = .ollama;config.search.endpoint="http://127.0.0.1:1"
        config.captureOnLaunch=false;config.automaticMaintenance=false;try config.save(root:root)
        let loads=ImportEmbeddingLoads(),apple=LocalEmbedder(loadModel:{loads.load();return nil})
        let app=try AppModel(root:root,startServices:false,localEmbedder:apple);owned.append((root,app))
        var saved=app.settings;saved.search.provider = .apple;try saved.save(root:root)
        let file=root.appendingPathComponent("authored.json")
        try JSONEncoder().encode([Memory(id:"owned-source",text:"Authored source must not publish under a changed model choice")]).write(to:file)
        app.importJSONFile(file)
        let deadline=ContinuousClock.now.advanced(by:.seconds(15))
        while app.hasPendingJSONImport,ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(10))}
        XCTAssertFalse(app.hasPendingJSONImport);XCTAssertNotNil(app.errorMessage)
        XCTAssertTrue(app.importStatus.contains("Saved search settings changed"))
        XCTAssertEqual(try app.store.stats().count,0);XCTAssertEqual(loads.value,0)
        XCTAssertEqual(app.settings.search.provider,.ollama)
        XCTAssertEqual(AppSettings.load(root:root).search.provider,.apple)
    }

    func testJSONAndLimitlessFollowTheSavedSearchProviderWithoutLoadingUnusedAppleModel()async throws {
        for provider in EmbeddingProvider.allCases {
            for limitless in [false,true] {
                let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-selected-import-"+UUID().uuidString)
                try Paths.ensure(root)
                var config=AppSettings();config.search.provider=provider;config.search.endpoint="http://127.0.0.1:1"
                config.captureOnLaunch=false;config.automaticMaintenance=false;try config.save(root:root)
                let loads=ImportEmbeddingLoads(),apple=LocalEmbedder(loadModel:{loads.load();return nil})
                let app=try AppModel(root:root,startServices:false,localEmbedder:apple);owned.append((root,app));XCTAssertEqual(loads.value,0)
                let file=root.appendingPathComponent("authored.json")
                if limitless {
                    try Data(#"{"data":{"lifelogs":[{"id":"owned-source","title":"Owned import","markdown":"Amber owns this authored task","startTime":"2026-12-02T12:00:00Z","endTime":"2026-12-02T12:01:00Z"}]}}"#.utf8).write(to:file)
                }else {try JSONEncoder().encode([Memory(id:"owned-source",title:"Owned import",text:"Amber owns this authored task")]).write(to:file)}
                app.importJSONFile(file,limitlessAPI:limitless)
                let deadline=ContinuousClock.now.advanced(by:.seconds(15))
                while app.hasPendingJSONImport,ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(10))}
                XCTAssertFalse(app.hasPendingJSONImport);XCTAssertNil(app.errorMessage)
                XCTAssertEqual(try app.store.stats().count,1)
                let hits=try app.store.search(.init(query:"Amber"),mode:.keyword)
                XCTAssertEqual(hits.count,1);XCTAssertEqual(hits.first?.memory.text,limitless ? "Imported Limitless API lifelog\nSource ID: owned-source\nStart: 2026-12-02T12:00:00Z\nEnd: 2026-12-02T12:01:00Z\n\nMarkdown:\nAmber owns this authored task\n":"Amber owns this authored task")
                XCTAssertEqual(loads.value,provider == .apple ? 1:0,"Unused Apple loading: provider=\(provider), Limitless=\(limitless)")
                XCTAssertFalse(app.isCapturing);XCTAssertFalse(app.settings.apiEnabled)
            }
        }
    }
}
