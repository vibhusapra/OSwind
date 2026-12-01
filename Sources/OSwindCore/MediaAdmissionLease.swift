import Foundation
import Darwin

/// Shared by supported retained-media writers; full-library inventory/cleanup takes
/// an exclusive lease. Waiting acquisitions precede SQLite/store locks. Cleanup
/// already under a store lock may only attempt a nonblocking exclusive reservation.
public final class MediaAdmissionLease:@unchecked Sendable {
    private let lock=NSLock()
    private var file:Int32
    private let rootDevice:Int32,rootInode:UInt64
    private let exclusive:Bool
    private init(_ file:Int32,root:stat,exclusive:Bool) {self.file=file;rootDevice=root.st_dev;rootInode=root.st_ino;self.exclusive=exclusive}
    func withActive<T>(for identity:BackupFileStamp,_ body:() throws -> T) throws -> T {
        lock.lock();defer {lock.unlock()}
        guard file>=0,rootDevice==identity.device,rootInode==identity.inode else {throw OSwindError.invalid("Use an active media reservation from this library")}
        return try body()
    }
    func withExclusive<T>(for identity:BackupFileStamp,_ body:() throws -> T) throws -> T {
        lock.lock();defer {lock.unlock()}
        guard exclusive,file>=0,rootDevice==identity.device,rootInode==identity.inode else {throw OSwindError.invalid("Cleanup requires an active exclusive reservation from this library")}
        return try body()
    }
    public func release() {
        lock.lock();let released=file>=0
        if released {flock(file,LOCK_UN);close(file);file = -1}
        lock.unlock()
        if released && !exclusive {PendingMediaCleanupSignal.post(device:rootDevice,inode:rootInode,event:.writerReleased)}
    }
    deinit {release()}
    static func acquire(root:URL,exclusive:Bool,timeout:TimeInterval=30,expectedRoot:BackupFileStamp?=nil,onBusy:(()->Void)?=nil) throws -> MediaAdmissionLease {
        try Task.checkCancellation()
        let opened=root.standardizedFileURL.resolvingSymlinksInPath().path.withCString {path in
            let file=open(path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            return (file,file<0 ? errno:0)
        }
        let directory=opened.0
        guard directory>=0 else {throw OSwindError.unavailable("Cannot open the media admission directory (POSIX \(opened.1))")};defer {close(directory)}
        return try acquire(directory:directory,exclusive:exclusive,timeout:timeout,expectedRoot:expectedRoot,onBusy:onBusy)
    }
    static func acquire(directory:Int32,exclusive:Bool,timeout:TimeInterval=30,expectedRoot:BackupFileStamp?=nil,onBusy:(()->Void)?=nil) throws -> MediaAdmissionLease {
        try Task.checkCancellation()
        var rootMetadata=stat()
        let inspected=fstat(directory,&rootMetadata),inspectionError=errno
        guard inspected==0 else {throw OSwindError.unavailable("Cannot inspect the media directory (POSIX \(inspectionError))")}
        if let expectedRoot {guard rootMetadata.st_dev==expectedRoot.device,rootMetadata.st_ino==expectedRoot.inode else {throw OSwindError.invalid("The library directory changed. Reopen the intended library before writing or wiping.")}}
        let name=".media-admission.lock"
        // Capture errno before Swift releases the temporary C string. Do not
        // guess a recovery policy or expose the library path in the message.
        let opened=name.withCString {path in
            let file=openat(directory,path,O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC,0o600)
            return (file,file<0 ? errno:0)
        }
        let file=opened.0
        guard file>=0 else {throw OSwindError.unavailable("Cannot open the media admission lock (POSIX \(opened.1))")}
        var retained=false;defer {if !retained {close(file)}}
        var initial=stat();guard fstat(file,&initial)==0,initial.st_mode & S_IFMT==S_IFREG,initial.st_uid==getuid(),initial.st_nlink==1,initial.st_mode & 0o077==0 else {throw OSwindError.invalid("The media admission lock must be a private regular file")}
        let deadline=ProcessInfo.processInfo.systemUptime+timeout
        while flock(file,(exclusive ? LOCK_EX:LOCK_SH) | LOCK_NB) != 0 {
            guard errno==EWOULDBLOCK || errno==EAGAIN || errno==EINTR else {throw OSwindError.unavailable("Cannot reserve retained-media access")}
            if errno==EWOULDBLOCK || errno==EAGAIN {onBusy?()}
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime<deadline else {throw OSwindError.unavailable("Retained media is busy. Let the active recording or cleanup finish, then retry.")}
            Thread.sleep(forTimeInterval:0.02)
        }
        var current=stat();guard fstatat(directory,name,&current,AT_SYMLINK_NOFOLLOW)==0,current.st_dev==initial.st_dev,current.st_ino==initial.st_ino else {throw OSwindError.invalid("The media admission lock changed")}
        try Task.checkCancellation();retained=true;return MediaAdmissionLease(file,root:rootMetadata,exclusive:exclusive)
    }
}
public extension MemoryStore {
    /// Keep the lease until newly written retained files have either been admitted
    /// to SQLite or removed. Raw manual file writers must opt into this protocol.
    func mediaWriteLease() throws -> MediaAdmissionLease {
        let lease=try MediaAdmissionLease.acquire(root:root,exclusive:false,expectedRoot:mediaRootIdentity)
        do {try withRoutineDatabase {_ in ()};return lease} catch {lease.release();throw error}
    }
}

extension MemoryStore {
    func requireMediaRootIdentity() throws {
        let tree=try BackupFileTree(root:root.standardizedFileURL.resolvingSymlinksInPath())
        try tree.withRootDirectory {file in var current=stat();guard fstat(file,&current)==0,current.st_dev==mediaRootIdentity.device,current.st_ino==mediaRootIdentity.inode else {throw OSwindError.invalid("The library directory changed. Reopen the intended library before cleanup.")}}
        try tree.requireRootIdentity(at:root)
    }
}
