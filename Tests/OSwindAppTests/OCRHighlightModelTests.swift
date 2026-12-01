import XCTest
import OSwindCore
@testable import OSwind

private final class OCRSelectionGate: @unchecked Sendable {
    let entered = XCTestExpectation(description:"Old OCR selection started")
    let exited = XCTestExpectation(description:"Old OCR selection returned")
    private let condition = NSCondition()
    private var released = false
    private var wasMainThread = false
    var mainThread:Bool {condition.lock();defer {condition.unlock()};return wasMainThread}
    func wait() {
        condition.lock();wasMainThread = Thread.isMainThread;entered.fulfill()
        let deadline = Date().addingTimeInterval(10)
        while !released {
            if !condition.wait(until:deadline) {break}
        }
        condition.unlock();exited.fulfill()
    }
    func release() {condition.lock();released = true;condition.broadcast();condition.unlock()}
}

@MainActor final class OCRHighlightModelTests: XCTestCase {
    private func input(_ query:String,x:Double = 0.1) -> OCRHighlightInput {
        .init(regions:[.init(text:query,x:x,y:0.2,width:0.4,height:0.1)],query:query,all:false)
    }
    private func ready(_ model:OCRHighlightModel,_ input:OCRHighlightInput) async throws {
        let deadline = ContinuousClock.now.advanced(by:.seconds(5))
        while model.selection(for:input) == nil,ContinuousClock.now < deadline {try await Task.sleep(for:.milliseconds(2))}
        XCTAssertNotNil(model.selection(for:input))
    }
    func testCurrentInputHasMatchingIndicesAndForeignFrameCannotReuseThem() async throws {
        let current = input("budget"),model = OCRHighlightModel()
        model.update(current);try await ready(model,current)
        XCTAssertEqual(model.selection(for:current)?.indices,[0])
        XCTAssertNil(model.selection(for:input("other")))
        XCTAssertNil(model.selection(for:input("budget",x:0.5)))
        model.cancel();XCTAssertNil(model.selection(for:current))
    }
    func testLateOldSelectionCannotReplaceANewerQuery() async throws {
        let old = input("old"),new = input("new"),gate = OCRSelectionGate()
        let oldResult = EvidenceText.regionHighlights(old.regions,query:old.query)
        let model = OCRHighlightModel {value in
            if value.query == "old" {gate.wait();return oldResult}
            return EvidenceText.regionHighlights(value.regions,query:value.query,all:value.all)
        }
        model.update(old);await fulfillment(of:[gate.entered],timeout:5)
        XCTAssertFalse(gate.mainThread)
        model.update(new);try await ready(model,new)
        gate.release();await fulfillment(of:[gate.exited],timeout:5)
        for _ in 0..<4 {await Task.yield()}
        XCTAssertNil(model.selection(for:old));XCTAssertEqual(model.selection(for:new)?.indices,[0])
        model.cancel()
    }
    func testDeparturePreventsAnUncooperativeLateWorkerFromDrawing() async throws {
        let current = input("budget"),gate = OCRSelectionGate()
        let result = EvidenceText.regionHighlights(current.regions,query:current.query)
        let model = OCRHighlightModel {_ in gate.wait();return result}
        model.update(current);await fulfillment(of:[gate.entered],timeout:5);model.cancel()
        gate.release();await fulfillment(of:[gate.exited],timeout:5)
        for _ in 0..<4 {await Task.yield()}
        XCTAssertNil(model.selection(for:current))
    }
}
