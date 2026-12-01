import XCTest
import Darwin
@testable import OSwindCore

final class MediaAdmissionDiagnosticTests:XCTestCase {
    private func root() throws -> URL {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent("owned-media-diagnostic-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        return url
    }
    private func assertCode(_ code:Int32,phase:String,path:URL,_ body:()throws->Void,file:StaticString=#filePath,line:UInt=#line) {
        XCTAssertThrowsError(try body(),file:file,line:line) {error in
            let message=error.localizedDescription
            XCTAssertTrue(message.contains(phase),file:file,line:line)
            XCTAssertTrue(message.contains("POSIX \(code)"),file:file,line:line)
            XCTAssertFalse(message.contains(path.path),file:file,line:line)
        }
    }
    func testMissingRootReportsTheActualDirectoryErrorWithoutItsPath() throws {
        let url=try root();try FileManager.default.removeItem(at:url)
        assertCode(ENOENT,phase:"media admission directory",path:url) {_ = try MediaAdmissionLease.acquire(root:url,exclusive:false)}
        XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
    }
    func testBadDescriptorReportsInspectionError() throws {
        let url=try root();defer {try? FileManager.default.removeItem(at:url)}
        assertCode(EBADF,phase:"inspect the media directory",path:url) {_ = try MediaAdmissionLease.acquire(directory:-1,exclusive:false)}
    }
    func testUnlinkedButHeldDirectoryReportsLockCreationError() throws {
        let url=try root(),directory=open(url.path,O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        XCTAssertGreaterThanOrEqual(directory,0);defer {if directory>=0 {close(directory)};try? FileManager.default.removeItem(at:url)}
        XCTAssertEqual(rmdir(url.path),0)
        assertCode(ENOENT,phase:"media admission lock",path:url) {_ = try MediaAdmissionLease.acquire(directory:directory,exclusive:false)}
        XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
    }
    func testSymlinkLockStillRefusesAndNeverChangesForeignBytes() throws {
        let url=try root();defer {try? FileManager.default.removeItem(at:url)}
        let foreign=url.appendingPathComponent("foreign"),bytes=Data("owned foreign sentinel".utf8)
        try bytes.write(to:foreign);try FileManager.default.createSymbolicLink(at:url.appendingPathComponent(".media-admission.lock"),withDestinationURL:foreign)
        assertCode(ELOOP,phase:"media admission lock",path:url) {_ = try MediaAdmissionLease.acquire(root:url,exclusive:false)}
        XCTAssertEqual(try Data(contentsOf:foreign),bytes)
    }
}
