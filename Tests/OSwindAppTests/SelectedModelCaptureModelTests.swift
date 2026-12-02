import XCTest
@testable import OSwindCore
@testable import OSwind

@MainActor final class SelectedModelCaptureModelTests:XCTestCase {
    private var owned:(URL,AppModel)?
    override func tearDown()async throws {
        if let (root,app)=owned {app.prepareForLibrarySwitch();await app.cancelExternalWorkAndWait();try app.store.close();try FileManager.default.removeItem(at:root)}
        owned=nil
    }
    func testUnembeddedShortCaptureQueuesSelectedAppleCatchup()async throws {
        guard LocalEmbedder().available else {throw XCTSkip("Native Apple sentence model is not installed")}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-capture-choice-catchup-"+UUID().uuidString)
        var settings=AppSettings();settings.captureOnLaunch=false;settings.automaticMaintenance=false;settings.entityAutomaticIndex=false;settings.search.indexOnLowPower=true
        try Paths.ensure(root);try settings.save(root:root)
        let app=try AppModel(root:root,startServices:false);owned=(root,app)
        try await SourceWorkTestJob.settle(app)
        let completed=XCTestExpectation(description:"Current Apple provider indexes a source admitted without a parent vector")
        app.searchWorkCompleted={if $0 == .automaticText {completed.fulfill()}}
        let memory=Memory(id:"owned-provider-transition",kind:.screen,app:"Owned",text:"Maya owns the cobalt orchid release.")
        try app.store.insert(memory)
        // The real capture callback can arrive after a provider setting changes
        // while an already admitted source is completing.
        app.capture.onCapture?(memory)
        await fulfillment(of:[completed],timeout:5)
        let saved=try XCTUnwrap(app.store.get(memory.id))
        XCTAssertEqual(saved.text,memory.text);XCTAssertNil(saved.embedding,"Background indexes keep vectors separate from immutable source payloads")
        XCTAssertEqual(try app.store.vectorCount(modelID:"apple-nl-sentence-en-v1"),1)
        XCTAssertEqual(try app.store.embeddingDimensions(modelID:"apple-nl-sentence-en-v1"),512)
        let result=try await RetrievalEngine(store:app.store).search(.init(query:"Who owns the release?"),mode:.semantic,configuration:app.settings.search)
        XCTAssertEqual(result.hits.map(\.id),[memory.id])
    }
}
