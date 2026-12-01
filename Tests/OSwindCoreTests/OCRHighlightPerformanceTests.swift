import XCTest
@testable import OSwindCore

final class OCRHighlightPerformanceTests: XCTestCase {
    func testOwnedWarmRegionSelection() throws {
        guard let path = ProcessInfo.processInfo.environment["OSWIND_OCR_HIGHLIGHT_BENCH_DIR"] else {
            throw XCTSkip("Explicit owned OCR highlight measurement directory required")
        }
        let root = URL(fileURLWithPath:path)
        var directory:ObjCBool = false
        guard root.path == path,root.standardizedFileURL.path == path,root.resolvingSymlinksInPath().path == path,
              FileManager.default.fileExists(atPath:path,isDirectory:&directory),directory.boolValue else {
            throw OSwindError.invalid("Existing canonical owned OCR measurement directory required")
        }
        var cases = [[String:Any]]()
        for count in [200,2000,100000] {
            let regions = (0..<count).map {index in
                TextRegion(text:index % 10 == 0 ? "Cobalt budget approved for the authored release":"Unrelated authored project source context",
                           x:0.1,y:0.2,width:0.7,height:0.1)
            }
            for mode in ["matching","absent","all"] {
                let query = mode == "matching" ? "budget":"absentneedle",all = mode == "all"
                let expected = Array((0..<min(4096,count)).filter {all || mode == "matching" && $0 % 10 == 0}.prefix(256))
                var samples = [[String:Any]]()
                for round in -2..<15 {
                    let start = ContinuousClock.now
                    let selected = EvidenceText.regionHighlights(regions,query:query,all:all)
                    let elapsed = start.duration(to:.now).components
                    XCTAssertEqual(selected.indices,expected)
                    XCTAssertEqual(selected.scanLimited,count > 4096)
                    if round >= 0 {
                        samples.append(["round":round,"elapsedMS":Double(elapsed.seconds)*1000 + Double(elapsed.attoseconds)/1e15,
                            "inspected":selected.inspectedCount,"matched":selected.matchedCount,"drawn":selected.indices.count,
                            "scanLimited":selected.scanLimited,"displayLimited":selected.displayLimited])
                    }
                }
                cases.append(["regions":count,"mode":mode,"warmups":2,"measured":15,"samples":samples])
            }
        }
        let result:[String:Any] = ["cases":cases,"scope":"Warm pure lexical OCR-region selection on authored arrays already in memory. Shared-host wall time; excludes hydration, SwiftUI layout, pixel acquisition, energy and competitor runtime."]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("measurements.json"),options:.withoutOverwriting)
    }
}
