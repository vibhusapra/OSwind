import XCTest
import AppKit
import Vision
import CoreText
import ImageIO
import UniformTypeIdentifiers
import CryptoKit
@testable import OSwindCore

/// Explicit authored-pixel measurements; never screen capture or language-quality assertions.
@MainActor final class MultilingualOCRFixtureTests:XCTestCase {
    private struct Matrix:Decodable {
        struct Canvas:Decodable {let width:Int,height:Int,padding:Double,font:String}
        struct Style:Decodable {let id:String,fontSize:Double,background:Double,foreground:Double}
        struct Item:Decodable {let id:String,name:String,direction:String,languages:[String],lines:[String]}
        let canvas:Canvas,styles:[Style],items:[Item]
    }
    private func write(_ value:Any,to url:URL)throws {
        let data=try JSONSerialization.data(withJSONObject:value,options:[.prettyPrinted,.sortedKeys])
        try data.write(to:url,options:.withoutOverwriting)
    }
    private func pixels(_ item:Matrix.Item,_ style:Matrix.Style,_ canvas:Matrix.Canvas)throws -> (CGImage,[String:Any]) {
        let context=try XCTUnwrap(CGContext(data:nil,width:canvas.width,height:canvas.height,bitsPerComponent:8,
            bytesPerRow:canvas.width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray:style.background,alpha:1))
        context.fill(.init(x:0,y:0,width:canvas.width,height:canvas.height))
        let font=CTFontCreateWithName(canvas.font as CFString,style.fontSize,nil)
        let paragraph=NSMutableParagraphStyle();paragraph.lineSpacing=16;paragraph.paragraphSpacing=20
        paragraph.baseWritingDirection=item.direction=="rtl" ? .rightToLeft:item.direction=="ltr" ? .leftToRight:.natural
        paragraph.alignment=item.direction=="rtl" ? .right:.natural
        let source=item.lines.joined(separator:"\n")
        let attributed=NSAttributedString(string:source,attributes:[
            .font:font,.foregroundColor:CGColor(gray:style.foreground,alpha:1),.paragraphStyle:paragraph])
        let path=CGPath(rect:.init(x:canvas.padding,y:canvas.padding,
            width:Double(canvas.width)-2*canvas.padding,height:Double(canvas.height)-2*canvas.padding),transform:nil)
        let frame=CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attributed),CFRange(location:0,length:attributed.length),path,nil)
        let visible=CTFrameGetVisibleStringRange(frame)
        var fonts=Set<String>(),missing=[[String:Any]]()
        for line in CTFrameGetLines(frame) as! [CTLine] {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attributes=CTRunGetAttributes(run) as NSDictionary
                if let value=attributes[kCTFontAttributeName] {fonts.insert(CTFontCopyPostScriptName(value as! CTFont) as String)}
                let count=CTRunGetGlyphCount(run)
                var glyphs=[CGGlyph](repeating:0,count:count),indices=[CFIndex](repeating:0,count:count)
                CTRunGetGlyphs(run,CFRange(location:0,length:0),&glyphs)
                CTRunGetStringIndices(run,CFRange(location:0,length:0),&indices)
                let original=source as NSString
                for i in glyphs.indices where glyphs[i]==0 && indices[i]>=0 && indices[i]<original.length {
                    let character=original.substring(with:NSRange(location:indices[i],length:1))
                    if !character.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        missing.append(["utf16Index":indices[i],"character":character])
                    }
                }
            }
        }
        CTFrameDraw(frame,context)
        return (try XCTUnwrap(context.makeImage()),["sourceUTF16":attributed.length,"visibleUTF16":visible.length,
            "resolvedFonts":fonts.sorted(),"missingVisibleGlyphs":missing])
    }
    private func rows(_ regions:[TextRegion])->[[String:Any]] {
        regions.map {["text":$0.text,"x":$0.x,"y":$0.y,"width":$0.width,"height":$0.height]}
    }
    func testMeasureEveryAuthoredLanguageAndStyleThroughActualNativeOCRPaths()throws {
        guard let destination=ProcessInfo.processInfo.environment["OSWIND_TEST_MULTILINGUAL_OCR_OUTPUT"],
              let fixture=ProcessInfo.processInfo.environment["OSWIND_TEST_MULTILINGUAL_OCR_FIXTURE"] else {
            throw XCTSkip("Explicit authored multilingual fixture and new output directory required")
        }
        let root=URL(fileURLWithPath:destination),manager=FileManager.default
        XCTAssertFalse(manager.fileExists(atPath:root.path),"Measurements require a new output directory")
        try manager.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let images=root.appendingPathComponent("images"),results=root.appendingPathComponent("cases")
        try manager.createDirectory(at:images,withIntermediateDirectories:false)
        try manager.createDirectory(at:results,withIntermediateDirectories:false)
        let data=try Data(contentsOf:URL(fileURLWithPath:fixture)),matrix=try JSONDecoder().decode(Matrix.self,from:data)
        try data.write(to:root.appendingPathComponent("fixture.json"),options:.withoutOverwriting)
        XCTAssertEqual(matrix.items.count,35);XCTAssertEqual(matrix.styles.count,3)
        let catalog=VNRecognizeTextRequest();catalog.recognitionLevel = .accurate
        let languages=try catalog.supportedRecognitionLanguages(),supported=Set(languages)
        try write(["os":ProcessInfo.processInfo.operatingSystemVersionString,"revision":catalog.revision,
                   "supportedLanguages":languages,"defaultRecognitionLanguages":catalog.recognitionLanguages,
                   "fixtureSHA256":SHA256.hash(data:data).map {String(format:"%02x",$0)}.joined()],to:root.appendingPathComponent("catalog.json"))
        let snapshot=SnapshotCaptureEnvironment().recognize
        var completed=0,nativeErrors=0,renderErrors=0,diagnosticErrors=0
        for item in matrix.items {for style in matrix.styles {
            let id=item.id+"-"+style.id
            let (image,render)=try pixels(item,style,matrix.canvas)
            let missing=try XCTUnwrap(render["missingVisibleGlyphs"] as? [[String:Any]])
            if !missing.isEmpty || render["sourceUTF16"] as? Int != render["visibleUTF16"] as? Int {renderErrors+=1}
            let bytes=NSMutableData(),encoder=try XCTUnwrap(CGImageDestinationCreateWithData(bytes,UTType.png.identifier as CFString,1,nil))
            CGImageDestinationAddImage(encoder,image,nil);XCTAssertTrue(CGImageDestinationFinalize(encoder))
            try (bytes as Data).write(to:images.appendingPathComponent(id+".png"),options:.withoutOverwriting)
            var routes=[[String:Any]]()
            for route in ["visual","snapshot"] {
                let begin=ProcessInfo.processInfo.systemUptime
                do {
                    let regions=try route=="visual" ? VisualOCR.regions(image):snapshot(image)
                    XCTAssertTrue(regions.allSatisfy {[$0.x,$0.y,$0.width,$0.height].allSatisfy(\.isFinite) && $0.width>0 && $0.height>0})
                    routes.append(["route":route,"regions":rows(regions),"text":regions.map(\.text).joined(separator:"\n"),
                                   "seconds":ProcessInfo.processInfo.systemUptime-begin])
                }catch {nativeErrors+=1;routes.append(["route":route,"error":String(describing:error),"seconds":ProcessInfo.processInfo.systemUptime-begin])}
            }
            var diagnostic:[String:Any]=["state":"unsupported-language-identifiers","oracleLanguages":item.languages]
            if Set(item.languages).isSubset(of:supported) {
                let request=VNRecognizeTextRequest();request.recognitionLevel = .accurate
                request.usesLanguageCorrection=true;request.automaticallyDetectsLanguage=true;request.recognitionLanguages=item.languages
                do {
                    try VNImageRequestHandler(cgImage:image).perform([request])
                    let regions=(request.results ?? []).compactMap {observation -> TextRegion? in
                        guard let text=observation.topCandidates(1).first?.string else {return nil}
                        let b=observation.boundingBox;return .init(text:text,x:b.minX,y:b.minY,width:b.width,height:b.height)
                    }
                    diagnostic=["state":"language-known-diagnostic-only","oracleLanguages":item.languages,"regions":rows(regions),"text":regions.map(\.text).joined(separator:"\n")]
                }catch {diagnosticErrors+=1;diagnostic=["state":"diagnostic-error","oracleLanguages":item.languages,"error":String(describing:error)]}
            }
            try write(["id":id,"item":item.id,"style":style.id,"expected":item.lines.joined(separator:"\n"),
                       "nativeCatalogSupportsAllIdentifiers":Set(item.languages).isSubset(of:supported),
                       "render":render,"imageSHA256":SHA256.hash(data:bytes as Data).map {String(format:"%02x",$0)}.joined(),
                       "routes":routes,"diagnostic":diagnostic],to:results.appendingPathComponent(id+".json"))
            completed+=1
            let progress:[String:Any]=["completed":completed,"total":105,"nativeErrors":nativeErrors,"renderErrors":renderErrors]
            try JSONSerialization.data(withJSONObject:progress,options:[.sortedKeys]).write(to:root.appendingPathComponent("progress.json"),options:.atomic)
        }}
        try write(["state":"measurement-complete","cases":completed,"nativeCalls":completed*2,"nativeErrors":nativeErrors,
                   "renderErrors":renderErrors,"diagnosticErrors":diagnosticErrors,
                   "scope":"Actual native OCR on authored pixels. Test completion validates collection, not language-quality accuracy. Oracle-language diagnostics remain separate from shipping outputs. No screen/audio capture or natural desktop/power/competitor claim."],to:root.appendingPathComponent("measurement.json"))
        XCTAssertEqual(completed,105);XCTAssertEqual(nativeErrors,0);XCTAssertEqual(renderErrors,0)
    }
}
