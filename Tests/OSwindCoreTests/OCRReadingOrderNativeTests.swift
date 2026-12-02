import XCTest
import AppKit
import CoreText
import CoreVideo
import Vision
import ImageIO
import UniformTypeIdentifiers
@testable import OSwindCore

@MainActor final class OCRReadingOrderNativeTests:XCTestCase {
    private struct Fixture:Decodable {
        struct Canvas:Decodable {let width:Int,height:Int,padding:Double}
        struct Style:Decodable {let id:String,fontSize:Double,background:Double,foreground:Double}
        struct Item:Decodable {
            struct Column:Decodable {let direction:String,lines:[String],topOffset:Double?}
            let id:String,columns:[Column],expectedFlow:Bool
        }
        let canvas:Canvas,styles:[Style],items:[Item]
    }
    private func write(_ value:Any,_ url:URL)throws {
        try JSONSerialization.data(withJSONObject:value,options:[.prettyPrinted,.sortedKeys]).write(to:url,options:.withoutOverwriting)
    }
    private func image(_ item:Fixture.Item,_ style:Fixture.Style,_ canvas:Fixture.Canvas)throws -> CGImage {
        let context=try XCTUnwrap(CGContext(data:nil,width:canvas.width,height:canvas.height,bitsPerComponent:8,bytesPerRow:canvas.width*4,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray:style.background,alpha:1));context.fill(.init(x:0,y:0,width:canvas.width,height:canvas.height))
        let width=(Double(canvas.width)-2*canvas.padding-48*Double(item.columns.count-1))/Double(item.columns.count)
        for (index,column) in item.columns.enumerated() {
            let paragraph=NSMutableParagraphStyle();paragraph.lineSpacing=16;paragraph.paragraphSpacing=20
            paragraph.baseWritingDirection=column.direction=="rtl" ? .rightToLeft:column.direction=="ltr" ? .leftToRight:.natural
            paragraph.alignment=column.direction=="rtl" ? .right:.natural
            let text=NSAttributedString(string:column.lines.joined(separator:"\n"),attributes:[
                .font:CTFontCreateWithName("Helvetica" as CFString,style.fontSize,nil),
                .foregroundColor:CGColor(gray:style.foreground,alpha:1),.paragraphStyle:paragraph])
            let path=CGPath(rect:.init(x:canvas.padding+Double(index)*(width+48),y:canvas.padding,width:width,height:Double(canvas.height)-2*canvas.padding-(column.topOffset ?? 0)),transform:nil)
            let frame=CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text),CFRange(location:0,length:text.length),path,nil)
            XCTAssertEqual(CTFrameGetVisibleStringRange(frame).length,text.length)
            CTFrameDraw(frame,context)
        }
        return try XCTUnwrap(context.makeImage())
    }
    private func buffer(_ image:CGImage)throws -> CVPixelBuffer {
        var candidate:CVPixelBuffer?
        let code=CVPixelBufferCreate(kCFAllocatorDefault,image.width,image.height,kCVPixelFormatType_32BGRA,
            [kCVPixelBufferCGImageCompatibilityKey:true,kCVPixelBufferCGBitmapContextCompatibilityKey:true] as CFDictionary,&candidate)
        XCTAssertEqual(code,kCVReturnSuccess);let value=try XCTUnwrap(candidate)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(value,[]),kCVReturnSuccess)
        defer {CVPixelBufferUnlockBaseAddress(value,[])}
        let context=try XCTUnwrap(CGContext(data:CVPixelBufferGetBaseAddress(value),width:image.width,height:image.height,bitsPerComponent:8,
            bytesPerRow:CVPixelBufferGetBytesPerRow(value),space:CGColorSpaceCreateDeviceRGB(),
            bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue))
        context.draw(image,in:.init(x:0,y:0,width:image.width,height:image.height))
        return value
    }
    private func rows(_ values:[TextRegion])->[[String:Any]] {values.map {["text":$0.text,"x":$0.x,"y":$0.y,"width":$0.width,"height":$0.height]}}
    func testSeparateNewFlowsColumnsAndPixelBufferThroughNativeOCR()throws {
        guard let destination=ProcessInfo.processInfo.environment["OSWIND_TEST_OCR_LAYOUT_OUTPUT"],
              let input=ProcessInfo.processInfo.environment["OSWIND_TEST_OCR_LAYOUT_FIXTURE"] else {throw XCTSkip("Explicit authored OCR layout inputs and new output required")}
        let root=URL(fileURLWithPath:destination);XCTAssertFalse(FileManager.default.fileExists(atPath:root.path))
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let data=try Data(contentsOf:URL(fileURLWithPath:input)),fixture=try JSONDecoder().decode(Fixture.self,from:data)
        try data.write(to:root.appendingPathComponent("fixture.json"),options:.withoutOverwriting)
        XCTAssertEqual(fixture.items.count,5);XCTAssertEqual(fixture.styles.count,2)
        let snapshot=SnapshotCaptureEnvironment().recognize
        var completed=0
        for item in fixture.items {for style in fixture.styles {
            let id=item.id+"-"+style.id,image=try image(item,style,fixture.canvas),pixels=try buffer(image)
            let bytes=NSMutableData(),encoder=try XCTUnwrap(CGImageDestinationCreateWithData(bytes,UTType.png.identifier as CFString,1,nil))
            CGImageDestinationAddImage(encoder,image,nil);XCTAssertTrue(CGImageDestinationFinalize(encoder))
            try (bytes as Data).write(to:root.appendingPathComponent(id+".png"),options:.withoutOverwriting)
            let request=VNRecognizeTextRequest();request.recognitionLevel = .accurate;request.usesLanguageCorrection=true;request.automaticallyDetectsLanguage=true
            try VNImageRequestHandler(cgImage:image).perform([request])
            let native=(request.results ?? []).compactMap {observation -> TextRegion? in
                guard let text=observation.topCandidates(1).first?.string else {return nil}
                let b=observation.boundingBox;return .init(text:text,x:b.minX,y:b.minY,width:b.width,height:b.height)
            }
            let visual=try VisualOCR.regions(image),captured=try snapshot(image),video=try VisualOCR.regions(pixels)
            // Compare original recognized strings rather than assuming that
            // test completion establishes perfect recognition in every script.
            XCTAssertFalse(native.isEmpty);XCTAssertEqual(visual.map(\.text).sorted(),native.map(\.text).sorted())
            XCTAssertEqual(captured.map(\.text),visual.map(\.text));XCTAssertEqual(video.map(\.text),visual.map(\.text))
            if !item.expectedFlow {XCTAssertEqual(visual.map(\.text),native.map(\.text),"Column layout must keep native reading order")}
            try write(["id":id,"expectedFlow":item.expectedFlow,"expected":item.columns.flatMap(\.lines).joined(separator:"\n"),
                       "native":rows(native),"visual":rows(visual),"snapshot":rows(captured),"pixelBuffer":rows(video),
                       "scope":"Separate fixed authored-layout validation. Native request is the original configuration control, not the old shipping binary. Buffer uses an explicit synthetic BGRA conversion; no desktop/video capture."],root.appendingPathComponent(id+".json"))
            completed+=1
        }}
        XCTAssertEqual(completed,10)
    }
}
