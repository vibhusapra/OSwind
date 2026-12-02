import XCTest
import AppKit
import SwiftUI
@testable import OSwindCore
@testable import OSwind

@MainActor final class RecommendedSearchSetupTests: XCTestCase {
    var root: URL!
    var app: AppModel!
    var installed = [InstalledModel]()
    var gates = [Gate]()
    let endpoint = "http://127.0.0.1:19381"
    actor Gate {
        let entered = XCTestExpectation(description: "Actual setup index entered")
        private var continuation: CheckedContinuation<Void, Never>?
        func wait() async { await withCheckedContinuation { continuation = $0; entered.fulfill() } }
        func release() { continuation?.resume(); continuation = nil }
    }
    func model(remote: Bool = false, embedding: Bool = true, digest: String = String(repeating: "a", count: 64)) throws -> InstalledModel {
        var value: [String: Any] = ["name": SearchConfiguration.defaultLocalModel, "digest": digest, "size": 640_000_000, "capabilities": [embedding ? "embedding" : "completion"]]
        if remote { value["remote_host"] = "https://owned.invalid" }
        return try JSONDecoder().decode(InstalledModel.self, from: JSONSerialization.data(withJSONObject: value))
    }
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("owned-recommended-search-" + UUID().uuidString)
        let operations = LocalModelLibraryOperations(models: { [weak self] _ in guard let self else { return [] }; return await self.installed }, runtime: { _ in "Owned runtime" }, pull: { _, _, _ in XCTFail("Selection must not download a model") }, start: { _ in XCTFail("Selection must not start a server"); return "Unexpected" })
        app = try AppModel(root: root, startServices: false, localModelSetup: LocalModelLibraryModel(operations: operations))
        app.settings.captureOnLaunch = false; app.settings.apiEnabled = false; app.settings.routinesEnabled = false; app.settings.automaticMaintenance = false
        app.settings.search.endpoint = endpoint; app.settings.search.indexOnLowPower = true; app.showOnboarding = false
    }
    override func tearDown() async throws {
        for gate in gates { await gate.release() }
        app.prepareForLibrarySwitch(); await app.cancelExternalWorkAndWait(); try app.store.close(); app = nil
        try? FileManager.default.removeItem(at: root)
    }
    func discover() async throws {
        app.localModels.inspect(.search)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while app.localModels.busy, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertFalse(app.localModels.busy)
    }
    func holdIndex() -> Gate {
        let gate = Gate(); gates.append(gate)
        app.searchWorkObserver = { phase in
            if phase == .textRebuild { await gate.wait(); throw CancellationError() }
        }
        return gate
    }
    func testRequiresDiscoveryWithoutAutomaticallyDownloadingOrChangingChoice() {
        let before = app.settings
        XCTAssertFalse(app.canUseRecommendedLocalSearch)
        app.useRecommendedLocalSearch()
        XCTAssertEqual(app.settings, before); XCTAssertFalse(app.indexing)
    }
    func testExplicitSelectionPersistsOnlySearchChoiceAndStartsActualOwnedIndex() async throws {
        installed = [try model()]; try await discover()
        let before = app.settings, gate = holdIndex()
        XCTAssertTrue(app.canUseRecommendedLocalSearch)
        app.useRecommendedLocalSearch(); await fulfillment(of: [gate.entered], timeout: 5)
        var expected = before; expected.search.provider = .ollama; expected.search.model = SearchConfiguration.defaultLocalModel
        XCTAssertEqual(app.settings, expected)
        XCTAssertEqual(AppSettings.load(root: root), expected)
        XCTAssertEqual(app.settings.search.endpoint, endpoint)
        XCTAssertTrue(app.indexing); XCTAssertTrue(app.hasPendingExitWork)
    }
    func testRemoteNonEmbeddingAndUnidentifiedModelsCannotBeSelected() async throws {
        for value in [try model(remote: true), try model(embedding: false), try model(digest: "invalid")] {
            installed = [value]; try await discover()
            let before = app.settings
            XCTAssertNil(app.recommendedLocalSearchModel); XCTAssertFalse(app.canUseRecommendedLocalSearch)
            app.useRecommendedLocalSearch(); XCTAssertEqual(app.settings, before); XCTAssertFalse(app.indexing)
        }
    }
    func testEndpointChangeCannotReuseAnotherServersInstalledSnapshot() async throws {
        installed = [try model()]; try await discover(); XCTAssertTrue(app.canUseRecommendedLocalSearch)
        app.settings.search.endpoint = "http://127.0.0.1:19382"
        XCTAssertFalse(app.canUseRecommendedLocalSearch)
        let before = app.settings; app.useRecommendedLocalSearch(); XCTAssertEqual(app.settings, before)
    }
    func testExistingIndexMustFinishBeforeOneClickSelection() async throws {
        installed = [try model()]; try await discover(); let gate = holdIndex()
        app.rebuildIndex(); await fulfillment(of: [gate.entered], timeout: 5)
        XCTAssertFalse(app.canUseRecommendedLocalSearch)
        let before = app.settings; app.useRecommendedLocalSearch(); XCTAssertEqual(app.settings, before)
    }
    func testRetiredWorkspaceCannotSelectOrStartIndex() async throws {
        installed = [try model()]; try await discover(); let before = app.settings
        app.prepareForLibrarySwitch(); XCTAssertFalse(app.canUseRecommendedLocalSearch)
        app.useRecommendedLocalSearch(); XCTAssertEqual(app.settings, before); XCTAssertFalse(app.indexing)
    }
    func testRefusedSettingsSaveCannotStartIndexOrOverwriteSymlinkTarget() async throws {
        installed = [try model()]; try await discover()
        let settingsFile = root.appendingPathComponent("settings.json"), target = root.appendingPathComponent("owned-settings-target.json")
        let original = try Data(contentsOf: settingsFile); try original.write(to: target)
        try FileManager.default.removeItem(at: settingsFile)
        try FileManager.default.createSymbolicLink(at: settingsFile, withDestinationURL: target)
        app.useRecommendedLocalSearch()
        XCTAssertFalse(app.indexing); XCTAssertNotNil(app.errorMessage)
        XCTAssertEqual(try Data(contentsOf: target), original)
    }
    func testRenderRecommendedSetupInBothAppearances() async throws {
        guard let path = ProcessInfo.processInfo.environment["OSWIND_SEARCH_SETUP_UI_QA_DIR"] else { throw XCTSkip("Explicit owned setup component output required") }
        let output = URL(fileURLWithPath: path); try Paths.ensure(output)
        for ready in [false, true] {
            if ready { installed = [try model()]; try await discover() }
            for dark in [false, true] {
                for width in [760.0, 540.0] {
                    let size = NSSize(width: width, height: 420)
                    let content = RecommendedSearchSetupView().padding(24).environmentObject(app)
                    let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(dark ? .dark : .light))
                    let window = NSWindow(contentRect: .init(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false; window.contentView = host
                    host.layoutSubtreeIfNeeded(); window.displayIfNeeded()
                    try await Task.sleep(for: .milliseconds(250))
                    host.layoutSubtreeIfNeeded(); window.displayIfNeeded()
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try bytes.write(to: output.appendingPathComponent("\(ready ? "ready" : "discover")-\(Int(width))-\(dark ? "dark" : "light").png"), options: .withoutOverwriting)
                    XCTAssertGreaterThan(bytes.count, 4000)
                    window.contentView = nil; window.close()
                }
            }
        }
    }
}

@MainActor final class RecommendedSearchSetupLiveTests: XCTestCase {
    func testExplicitExistingModelDiscoverySelectionAndCompleteIndex() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["OSWIND_TEST_SEARCH_SETUP"] == "1" else { throw XCTSkip("Explicit existing-model native setup only; no download or server start") }
        let endpoint = try XCTUnwrap(environment["OSWIND_TEST_SEARCH_SETUP_ENDPOINT"])
        let digest = try XCTUnwrap(environment["OSWIND_TEST_SEARCH_SETUP_DIGEST"])
        let output = URL(fileURLWithPath: try XCTUnwrap(environment["OSWIND_TEST_SEARCH_SETUP_OUTPUT"]))
        guard !FileManager.default.fileExists(atPath: output.path) else { throw OSwindError.invalid("Owned setup output already exists; do not repeat") }
        try Paths.ensure(output)
        let root = output.appendingPathComponent("owned-library")
        let app = try AppModel(root: root, startServices: false)
        app.showOnboarding = false
        app.settings.captureOnLaunch = false; app.settings.apiEnabled = false
        app.settings.routinesEnabled = false; app.settings.automaticMaintenance = false
        app.settings.search.endpoint = endpoint; app.settings.search.indexOnLowPower = true
        var originals = [Memory]()
        for i in 0..<12 {
            let memory = Memory(id: "owned-setup-\(i)", app: "Owned test", title: "Local search fixture \(i)", text: "Authored local indexing fixture \(i). The observatory stores telescope calibration notes and spectral measurements.")
            try app.store.insert(memory); originals.append(memory)
        }
        do {
            let before = app.settings
            XCTAssertFalse(app.canUseRecommendedLocalSearch)
            app.localModels.inspect(.search)
            let discovered = ContinuousClock.now.advanced(by: .seconds(30))
            while app.localModels.busy, ContinuousClock.now < discovered { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertFalse(app.localModels.busy)
            let model = try XCTUnwrap(app.recommendedLocalSearchModel)
            XCTAssertEqual(model.digest, digest)
            guard model.digest == digest else { throw OSwindError.invalid("Existing model digest changed") }
            XCTAssertEqual(app.settings, before); XCTAssertTrue(app.canUseRecommendedLocalSearch)
            app.useRecommendedLocalSearch()
            XCTAssertTrue(app.indexing)
            let completed = ContinuousClock.now.advanced(by: .seconds(180))
            while app.indexing, ContinuousClock.now < completed { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertFalse(app.indexing); XCTAssertTrue(app.indexStatus.hasPrefix("Search index ready"), app.indexStatus)
            var expected = before; expected.search.provider = .ollama; expected.search.model = SearchConfiguration.defaultLocalModel
            XCTAssertEqual(app.settings, expected); XCTAssertEqual(AppSettings.load(root: root), expected)
            let identity = "ollama:\(SearchConfiguration.defaultLocalModel)@\(digest):desktop-v1:d1024"
            XCTAssertEqual(try app.store.vectorCount(modelID: identity), originals.count)
            for memory in originals { XCTAssertEqual(try app.store.get(memory.id)?.text, memory.text) }
            let receipt: [String: Any] = ["state": "completed", "endpoint": endpoint, "modelID": identity, "indexed": try app.store.vectorCount(modelID: identity), "sourceCount": originals.count, "status": app.indexStatus, "persistedChoiceVerified": AppSettings.load(root: root) == expected, "scope": "Actual AppModel discovery, explicit recommended selection, persisted configuration and native index through existing local server. Twelve authored notes only; no download, server start, desktop capture, microphone or answer generation. Not a performance or retrieval quality benchmark."]
            let bytes = try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
            try bytes.write(to: output.appendingPathComponent("result.json"), options: .withoutOverwriting)
        } catch {
            app.prepareForLibrarySwitch(); await app.cancelExternalWorkAndWait(); try app.store.close(); throw error
        }
        app.prepareForLibrarySwitch(); await app.cancelExternalWorkAndWait(); try app.store.close()
    }
}

extension LocalModelLibraryTests {
    func testSetupOutcomesRetainTheirActualDestinationAndModel() async throws {
        let library = LocalModelLibraryModel(operations: operations(Calls()))
        library.configure(answer: answer, search: search); library.select(.search)
        library.pull(SearchConfiguration.defaultLocalModel); try await idle(library)
        XCTAssertEqual(library.downloadResult?.endpoint, search)
        XCTAssertEqual(library.downloadResult?.model, SearchConfiguration.defaultLocalModel)
        XCTAssertTrue(library.downloadResult?.message.contains(SearchConfiguration.defaultLocalModel) == true)
        library.startServer(); try await idle(library)
        XCTAssertEqual(library.startResult?.endpoint, search)
    }
}
