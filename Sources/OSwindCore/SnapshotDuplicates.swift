import Foundation
import CoreGraphics
import CryptoKit

/// Only digests and a retained-source identity survive an observation. Raster
/// normalization/hashing runs in the capture worker, never on the main actor.
struct SnapshotDuplicateSignature:Equatable,Sendable {
    static let maximumPixels=16_777_216
    let pixels:Data
    let context:Data
    enum PixelLayout:Sendable {case sourceRGB,normalizedRGBA}
    let layout:PixelLayout
    static func byteCount(width:Int,height:Int)->Int? {
        guard width>0,height>0,width<=maximumPixels,height<=maximumPixels/width else {return nil}
        return width*height*4
    }
    private static func rawPixels(_ image:CGImage)throws->Data? {
        guard image.bitsPerComponent==8,[24,32].contains(image.bitsPerPixel),
              let space=image.colorSpace,space.model == .rgb else {return nil}
        let profile:Data
        if let icc=space.copyICCData() {profile=icc as Data}
        else {
            // Device RGB has no ICC payload on this Mac. Bind that specific
            // standard space explicitly; unknown unprofiled spaces fall back.
            guard CFEqual(space,CGColorSpaceCreateDeviceRGB()) else {return nil}
            profile=Data("device-rgb-without-icc-v1".utf8)
        }
        guard byteCount(width:image.width,height:image.height) != nil,
              image.bytesPerRow>=image.width*(image.bitsPerPixel/8),
              image.bytesPerRow<=maximumPixels*4/image.height,
              let data=image.dataProvider?.data,
              CFDataGetLength(data)>=image.bytesPerRow*image.height,
              CFDataGetLength(data)<=maximumPixels*4,
              let bytes=CFDataGetBytePtr(data) else {return nil}
        try Task.checkCancellation()
        // Exclude row padding, but keep the exact source pixel representation,
        // color profile and alpha/byte-order interpretation. Unsupported layouts
        // use the normalized fallback. Different representations may do extra
        // work; no approximate thumbnail can hide a small visible change.
        var hash=SHA256();hash.update(data:Data("source-rgb-v1".utf8))
        let header=[UInt64(image.width),UInt64(image.height),UInt64(image.bitsPerComponent),UInt64(image.bitsPerPixel),UInt64(image.bitmapInfo.rawValue),UInt64(image.renderingIntent.rawValue)].map(\.bigEndian)
        header.withUnsafeBytes {hash.update(bufferPointer:$0)};hash.update(data:profile)
        let rowBytes=image.width*(image.bitsPerPixel/8)
        if image.bytesPerRow==rowBytes {
            hash.update(bufferPointer:UnsafeRawBufferPointer(start:bytes,count:rowBytes*image.height))
        } else {
            for row in 0..<image.height {
                if row%64==0 {try Task.checkCancellation()}
                hash.update(bufferPointer:UnsafeRawBufferPointer(start:bytes+row*image.bytesPerRow,count:rowBytes))
            }
        }
        return Data(hash.finalize())
    }
    static func make(_ image:CGImage,context:SnapshotDuplicateContext)throws->Self? {
        try Task.checkCancellation()
        guard let count=byteCount(width:image.width,height:image.height) else {return nil}
        let encoder=JSONEncoder();encoder.outputFormatting = .sortedKeys
        let binding=try encoder.encode(context),contextHash=Data(SHA256.hash(data:binding))
        if let pixels=try rawPixels(image) {try Task.checkCancellation();return .init(pixels:pixels,context:contextHash,layout:.sourceRGB)}
        var bytes=[UInt8](repeating:0,count:count)
        let drawn=bytes.withUnsafeMutableBytes {buffer->Bool in
            guard let cg=CGContext(data:buffer.baseAddress,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue) else {return false}
            cg.setBlendMode(.copy);cg.interpolationQuality = .none
            cg.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height));return true
        }
        guard drawn else {return nil};try Task.checkCancellation()
        var hash=SHA256();hash.update(data:Data("normalized-rgba-v1".utf8));var width=UInt64(image.width).bigEndian,height=UInt64(image.height).bigEndian
        withUnsafeBytes(of:&width){hash.update(bufferPointer:$0)};withUnsafeBytes(of:&height){hash.update(bufferPointer:$0)}
        bytes.withUnsafeBytes {hash.update(bufferPointer:$0)}
        try Task.checkCancellation()
        return .init(pixels:Data(hash.finalize()),context:contextHash,layout:.normalizedRGBA)
    }
}
struct SnapshotDuplicateContext:Encodable,Sendable {
    var app:String,bundle:String,title:String,frameTitle:String,url:String?,text:String
    var pid:Int32,processLaunchedAt:Date?,bounds:[Double]?,windowID:UInt32?,includeAccessibilityText:Bool
    init(_ context:WindowContext,frameTitle:String,windowID:UInt32?,includeAccessibilityText:Bool) {
        app=context.app;bundle=context.bundle;title=context.title;self.frameTitle=frameTitle;url=context.url
        text=includeAccessibilityText ? context.accessibilityText:"";pid=context.pid;processLaunchedAt=context.processLaunchedAt
        bounds=context.bounds.map {[Double($0.minX),Double($0.minY),Double($0.width),Double($0.height)]}
        self.windowID=windowID;self.includeAccessibilityText=includeAccessibilityText
    }
}
struct SnapshotDuplicateCache {
    static let capacity=64
    struct Entry:Sendable {var signature:SnapshotDuplicateSignature;var sourceID:String;var contentHash:String;var recordHash:Data;var imagePath:String?;var imageDigest:String?;var visit:UUID?}
    private var entries=[String:Entry](),order=[String]()
    var count:Int {entries.count}
    func entry(_ key:String)->Entry? {entries[key]}
    mutating func removeAll(){entries.removeAll();order.removeAll()}
    mutating func match(_ key:String,signature:SnapshotDuplicateSignature?)->Entry? {
        guard let signature,let entry=entries[key],entry.signature==signature else {return nil}
        order.removeAll {$0==key};order.append(key);return entry
    }
    mutating func remember(_ key:String,signature:SnapshotDuplicateSignature?,memory:Memory,visit:UUID?=nil,imageDigest:String?=nil) {
        order.removeAll {$0==key};entries.removeValue(forKey:key)
        guard let signature,let recordHash=SnapshotRecordIdentity.digest(memory) else {return}
        entries[key]=Entry(signature:signature,sourceID:memory.id,contentHash:memory.contentHash,recordHash:recordHash,imagePath:memory.imagePath,imageDigest:imageDigest,visit:visit);order.append(key)
        if order.count>Self.capacity {entries.removeValue(forKey:order.removeFirst())}
    }
}
