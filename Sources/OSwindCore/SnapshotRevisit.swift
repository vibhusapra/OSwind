import Foundation
import CryptoKit

/// A visit is an uninterrupted sequence of admitted observations in the same
/// focused context/scope. It is not continuous attention or a duration claim.
struct SnapshotVisitTracker {
    private var binding:Data?
    private var token=UUID()
    mutating func interrupt(){binding=nil;token=UUID()}
    @MainActor mutating func begin(_ context:WindowContext,frames:[SnapshotCaptureFrame])->UUID {
        let encoder=JSONEncoder();encoder.outputFormatting = .sortedKeys
        let context=SnapshotDuplicateContext(context,frameTitle:"",windowID:nil,includeAccessibilityText:false)
        let data=try? encoder.encode(context)
        let keys=try? encoder.encode(frames.map(\.display).sorted())
        let next=data.flatMap {body in keys.map {Data(SHA256.hash(data:body+$0))}}
        if next==nil || next != binding {token=UUID()};binding=next;return token
    }
}

enum SnapshotRecordIdentity {
    private struct Fields:Encodable {
        var app:String,bundle:String,title:String,url:String?,text:String,display:String?,regions:[TextRegion]
    }
    static func digest(_ memory:Memory)->Data? {
        guard memory.kind == .screen,memory.visualRecording==nil,memory.textObservation==nil,
              memory.audioPath==nil,memory.videoPath==nil,memory.originalEvidence==nil else {return nil}
        let encoder=JSONEncoder();encoder.outputFormatting = .sortedKeys
        guard let data=try? encoder.encode(Fields(app:memory.app,bundle:memory.bundleID,title:memory.title,url:memory.url,text:memory.text,display:memory.display,regions:memory.regions)) else {return nil}
        return Data(SHA256.hash(data:data))
    }
}
struct SnapshotReuse:Sendable {
    let source:Memory
    let lease:MediaAdmissionLease
    let imageStamp:BackupFileStamp?
    let imageDigest:String?
    static func read(_ entry:SnapshotDuplicateCache.Entry,store:MemoryStore)throws->Self? {
        let lease=try store.mediaWriteLease()
        do {
            guard let source=try store.get(entry.sourceID),source.contentHash==entry.contentHash,
                  SnapshotRecordIdentity.digest(source)==entry.recordHash,source.imagePath==entry.imagePath else {lease.release();return nil}
            var stamp:BackupFileStamp?
            if let path=source.imagePath {
                guard let expected=entry.imageDigest else {lease.release();return nil}
                let tree=try BackupFileTree(root:store.root.standardizedFileURL.resolvingSymlinksInPath())
                let identity=try tree.identity()
                guard identity.device==store.mediaRootIdentity.device,identity.inode==store.mediaRootIdentity.inode else {throw OSwindError.invalid("The library directory changed before screenshot reuse")}
                try tree.requireRootIdentity(at:store.root)
                do {
                    let before=try tree.withFile(path){_,metadata in metadata}
                    let digest=try tree.digest(path,limit:64*1024*1024)
                    let after=try tree.withFile(path){_,metadata in metadata}
                    guard before==after,digest.sha256==expected else {lease.release();return nil}
                    stamp=after
                }catch is CancellationError {throw CancellationError()}
                catch {try tree.requireRootIdentity(at:store.root);lease.release();return nil}
            }
            try Task.checkCancellation();return .init(source:source,lease:lease,imageStamp:stamp,imageDigest:entry.imageDigest)
        }catch {lease.release();throw error}
    }
    func freshMemory()->Memory {
        Memory(app:source.app,bundleID:source.bundleID,title:source.title,url:source.url,text:source.text,imagePath:source.imagePath,display:source.display,regions:source.regions)
    }
}
struct PreparedSnapshot:Sendable {
    var memory:Memory
    var data:Data?
    var lease:MediaAdmissionLease?
    var imageDigest:String?
    var sharedStamp:BackupFileStamp?
    var indexSource:String?
}
