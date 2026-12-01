#if DEBUG
import SwiftUI
import Vision
import CoreText
import ImageIO
import UniformTypeIdentifiers
import OSwindCore

/// Explicit own-component preview; no desktop, microphone or browser is read.
@MainActor enum OCRHighlightsPreview {
    static func memory(in model:AppModel) throws -> Memory {
        guard let context = CGContext(data:nil,width:800,height:400,bitsPerComponent:8,bytesPerRow:3200,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw OSwindError.unavailable("Cannot create authored OCR preview")
        }
        context.setFillColor(CGColor(gray:1,alpha:1));context.fill(CGRect(x:0,y:0,width:800,height:400))
        let font = CTFontCreateWithName("Helvetica" as CFString,36,nil)
        for (text,y) in [("Zephyr release Thursday",280.0),("Cobalt budget approved",180.0),("Unrelated source notes",80.0)] {
            let line = NSAttributedString(string:text,attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):CGColor(gray:0,alpha:1)])
            context.textPosition = CGPoint(x:40,y:y);CTLineDraw(CTLineCreateWithAttributedString(line),context)
        }
        guard let image = context.makeImage() else {throw OSwindError.unavailable("Authored OCR preview is unavailable")}
        let request = VNRecognizeTextRequest();request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true;request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage:image).perform([request])
        let regions = (request.results ?? []).compactMap {observation -> TextRegion? in
            guard let text = observation.topCandidates(1).first?.string else {return nil}
            let rect = observation.boundingBox
            return .init(text:text,x:rect.minX,y:rect.minY,width:rect.width,height:rect.height)
        }
        guard regions.count >= 3,EvidenceText.regionHighlights(regions,query:"budget").indices.count == 1 else {
            throw OSwindError.unavailable("Authored OCR preview did not produce the expected native text")
        }
        let relative = "images/authored-query-highlights.png",url = model.store.root.appendingPathComponent(relative)
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes,UTType.png.identifier as CFString,1,nil) else {
            throw OSwindError.unavailable("Cannot encode authored OCR preview")
        }
        CGImageDestinationAddImage(destination,image,nil)
        guard CGImageDestinationFinalize(destination) else {throw OSwindError.unavailable("Cannot finish authored OCR preview")}
        try (bytes as Data).write(to:url,options:.withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        let memory = Memory(id:"authored-query-highlight-source",app:"Authored pixel fixture",bundleID:"org.oswind.fixture",
            title:"Find the exact line",text:regions.map(\.text).joined(separator:"\n"),imagePath:relative,regions:regions)
        try model.store.insert(memory)
        model.selectedPIIScan = try model.store.piiScanStatus(memory.id,matching:memory)
        return memory
    }
}
#endif
