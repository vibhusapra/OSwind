import XCTest
import CoreGraphics
import CoreText
@testable import OSwindCore

final class OCRRegionHighlightTests: XCTestCase {
    private func region(_ text:String) -> TextRegion {.init(text:text,x:0.1,y:0.2,width:0.7,height:0.1)}
    func testMatchesUseOriginalIndicesAndSharedUnicodePrefixSemantics() {
        let regions = [region("Unrelated line"),region("Cafe\u{301} budget"),region("Thursday deadline"),region("杭州 release"),region("embudgeted")]
        let original = regions
        let selected = EvidenceText.regionHighlights(regions,query:"cafe deadlines 杭州 budget")
        XCTAssertEqual(selected.indices,[1,2,3]);XCTAssertEqual(selected.matchedCount,3)
        XCTAssertFalse(selected.scanLimited);XCTAssertFalse(selected.displayLimited)
        XCTAssertEqual(regions,original)
    }
    func testNoLexicalMatchDoesNotFallBackToUnrelatedBoxes() {
        let regions = [region("Blue project"),region("Budget approved")]
        XCTAssertEqual(EvidenceText.regionHighlights(regions,query:"orange").indices,[])
        XCTAssertEqual(EvidenceText.regionHighlights(regions,query:"  ").indices,[])
        let all = EvidenceText.regionHighlights(regions,query:"orange",all:true)
        XCTAssertEqual(all.indices,[0,1]);XCTAssertTrue(all.all)
    }
    func testInvalidAndOutOfImageCoordinatesCannotReachTheOverlay() {
        var invalid = [TextRegion]()
        for field in 0..<8 {
            var value = region("budget")
            switch field {
            case 0:value.x = .nan
            case 1:value.y = -.infinity
            case 2:value.width = .infinity
            case 3:value.height = 0
            case 4:value.x = -0.1
            case 5:value.y = 1
            case 6:value.width = 2
            default:value.height = -0.1
            }
            invalid.append(value)
        }
        let result = EvidenceText.regionHighlights(invalid+[region("budget")],query:"budget")
        XCTAssertEqual(result.indices,[8]);XCTAssertTrue(result.scanLimited)
    }
    func testImportedArrayAndDrawingBudgetsAreExplicit() {
        let total = OCRRegionHighlights.maximumInspectedRegions + 1
        let regions = (0..<total).map {region($0 == total-1 ? "needle":"unrelated")}
        let absent = EvidenceText.regionHighlights(regions,query:"needle")
        XCTAssertTrue(absent.indices.isEmpty);XCTAssertTrue(absent.scanLimited)
        let all = EvidenceText.regionHighlights(regions,query:"",all:true)
        XCTAssertEqual(all.indices,Array(0..<OCRRegionHighlights.maximumDrawnRegions))
        XCTAssertEqual(all.matchedCount,OCRRegionHighlights.maximumInspectedRegions)
        XCTAssertTrue(all.scanLimited);XCTAssertTrue(all.displayLimited)
    }
    func testOversizedTextAndQueryNeverClaimCompleteScanning() {
        let text = String(repeating:"x",count:OCRRegionHighlights.maximumRegionUTF16+1)+" needle"
        let clipped = EvidenceText.regionHighlights([region(text)],query:"needle")
        XCTAssertTrue(clipped.indices.isEmpty);XCTAssertTrue(clipped.scanLimited)
        let rows = Array(repeating:region(String(repeating:"x",count:OCRRegionHighlights.maximumRegionUTF16)),count:130)
        XCTAssertTrue(EvidenceText.regionHighlights(rows,query:"needle").scanLimited)
        let query = String(repeating:"🧑🏽‍💻",count:1000)+"budget"
        XCTAssertTrue(EvidenceText.regionHighlights([region("budget")],query:query).scanLimited)
    }
    func testCancellationReturnsNoPartialAuthorityToDraw() async {
        let regions = [region("budget")]
        let value = await Task.detached {
            withUnsafeCurrentTask {$0?.cancel()}
            return EvidenceText.regionHighlights(regions,query:"budget")
        }.value
        XCTAssertTrue(value.cancelled);XCTAssertTrue(value.indices.isEmpty)
    }
    func testActualVisionOnAuthoredPixelsLocatesOnlyTheBudgetLine() throws {
        let context = try XCTUnwrap(CGContext(data:nil,width:800,height:400,bitsPerComponent:8,bytesPerRow:3200,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray:1,alpha:1));context.fill(CGRect(x:0,y:0,width:800,height:400))
        let font = CTFontCreateWithName("Helvetica" as CFString,36,nil)
        for (line,y) in [("Zephyr release Thursday",280.0),("Cobalt budget approved",180.0),("Unrelated source notes",80.0)] {
            let text = NSAttributedString(string:line,attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):CGColor(gray:0,alpha:1)])
            context.textPosition = CGPoint(x:40,y:y);CTLineDraw(CTLineCreateWithAttributedString(text),context)
        }
        let image = try XCTUnwrap(context.makeImage()),regions = try VisualOCR.regions(image)
        XCTAssertGreaterThanOrEqual(regions.count,3)
        let selected = EvidenceText.regionHighlights(regions,query:"budget")
        XCTAssertEqual(selected.indices.count,1)
        let found = regions[try XCTUnwrap(selected.indices.first)]
        XCTAssertTrue(found.text.lowercased().contains("budget"));XCTAssertGreaterThan(found.y,0.4);XCTAssertLessThan(found.y,0.6)
    }
}
