import XCTest
@testable import OSwindCore

final class BrowserWindowPrivacyTests: XCTestCase {
    private let a = CGRect(x: 22, y: 52, width: 1200, height: 900)
    private let b = CGRect(x: 80, y: 100, width: 700, height: 500)
    private var process: BrowserProcessIdentity { .init(pid: 710, bundle: "com.google.Chrome", launchedAt: Date(timeIntervalSince1970: 100)) }
    private func fixture() -> BrowserWindowObservation {
        let physical = BrowserDesktopWindow(id: 42, pid: 710, frame: a)
        return .init(before: process, after: process, signatureTrusted: true,
                     sourceIDsBefore: [Data("511136002".utf8)], sourceIDsAfter: [Data("511136002".utf8)],
                     modes: [.normal], bounds: [a], visible: [true],
                     desktopBefore: [physical], desktopAfter: [physical], startedAt: 10, finishedAt: 10.1)
    }
    private func context(_ frame: CGRect? = nil) -> WindowContext {
        var result = WindowContext(app: "Owned", bundle: process.bundle, pid: process.pid,
                                   title: "Authored regular page", url: "https://owned.invalid/", accessibilityText: "Authored", secure: false,
                                   bounds: frame ?? a)
        result.processLaunchedAt = process.launchedAt
        return result
    }
    private func proof(_ value: BrowserWindowObservation, file: StaticString = #filePath, line: UInt = #line) throws -> BrowserWindowProof {
        guard case .regularWindows(let proof) = BrowserWindowPrivacy.admit(value) else {
            XCTFail("Expected an admitted owned normal window", file: file, line: line);throw NSError(domain: "Fixture", code: 1)
        }
        return proof
    }
    private func unknown(_ value: BrowserWindowObservation, file: StaticString = #filePath, line: UInt = #line) {
        guard case .unknown = BrowserWindowPrivacy.admit(value) else { XCTFail("Unverified data must not grant capture", file: file, line: line);return }
    }

    func testSourceSessionIDNeverBecomesCGWindowAuthority() throws {
        let value = try proof(fixture())
        XCTAssertEqual(Set(value.admittedWindows.keys), [42])
        XCTAssertTrue(value.permits(context(), windowID: 42, now: 10.2))
        XCTAssertFalse(value.permits(context(), windowID: 511136002, now: 10.2))
        XCTAssertFalse(value.permits(context(), windowID: 43, now: 10.2))
    }
    func testPrivateModeSuppressesEvenWhenPageTitleHasNoPrivateKeyword() {
        var value = fixture();value.modes = [.incognito];value.visible = [false]
        guard case .privateWindow(let identity) = BrowserWindowPrivacy.admit(value) else {return XCTFail("Known private must suppress")}
        XCTAssertEqual(identity, process)
    }
    func testKnownPrivateModeStillSuppressesAfterAnOverlongRead() {
        var value = fixture();value.modes = [.incognito];value.finishedAt = 11
        guard case .privateWindow = BrowserWindowPrivacy.admit(value) else {return XCTFail("Known private never becomes an unknown-mode opt-out")}
    }
    func testPrivateModeCannotTurnChangedProcessIntoAuthority() {
        var value = fixture();value.modes = [.incognito];value.after.launchedAt.addTimeInterval(1);unknown(value)
    }
    func testUnsignedOrDifferentBrowserCannotGrantCapture() {
        var value = fixture();value.signatureTrusted = false;unknown(value)
        value = fixture();value.before.bundle = "com.apple.Safari";value.after = value.before;unknown(value)
    }
    func testUnknownOrEmptyModeListRefuses() {
        var value = fixture();value.modes = [.unknown];unknown(value)
        value.modes = [];unknown(value)
    }
    func testChangedPIDOrProcessStartRefuses() {
        var value = fixture();value.after.pid += 1;unknown(value)
        value = fixture();value.after.launchedAt.addTimeInterval(1);unknown(value)
    }
    func testReorderedChangedAndDuplicateSourceIDsRefuse() {
        var value = fixture();value.sourceIDsAfter = [Data("different".utf8)];unknown(value)
        value = fixture();value.sourceIDsBefore = [Data(), Data()];value.sourceIDsAfter = value.sourceIDsBefore
        value.modes = [.normal, .normal];value.bounds = [a, b];value.visible = [true, true];unknown(value)
        value.sourceIDsBefore = [Data("a".utf8), Data("b".utf8)];value.sourceIDsAfter = value.sourceIDsBefore.reversed();unknown(value)
    }
    func testMissingMetadataAndOversizedSourceIDsRefuse() {
        var value = fixture();value.visible = [];unknown(value)
        value = fixture();value.bounds = [];unknown(value)
        value = fixture();value.sourceIDsBefore = [Data(repeating: 65, count: 65)];value.sourceIDsAfter = value.sourceIDsBefore;unknown(value)
    }
    func testReadDeadlineFutureClockAndExpiredProofRefuse() throws {
        var value = fixture();value.finishedAt = 10.501;unknown(value)
        value = fixture();value.finishedAt = 9;unknown(value)
        value = fixture();value.startedAt = .nan;unknown(value)
        let accepted = try proof(fixture())
        XCTAssertFalse(accepted.permits(context(), windowID: 42, now: 12.101))
        XCTAssertFalse(accepted.permits(context(), windowID: 42, now: 10))
        XCTAssertFalse(accepted.permits(context(), windowID: 42, now: .nan))
    }
    func testInvalidAndMissingBoundsNeverFallBackToTitle() throws {
        var value = fixture();value.bounds = [CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1)];unknown(value)
        value = fixture();value.bounds = [.zero];unknown(value)
        let accepted = try proof(fixture());var observed = context();observed.bounds = nil
        XCTAssertFalse(accepted.permits(observed, windowID: 42, now: 10.2))
    }
    func testCGWindowChangeOrForeignPIDRefuses() {
        var value = fixture();value.desktopAfter.append(.init(id: 43, pid: 710, frame: b));unknown(value)
        value = fixture();value.desktopBefore[0].pid = 711;value.desktopAfter = value.desktopBefore;unknown(value)
        value = fixture();value.desktopBefore[0].id = 0;value.desktopAfter = value.desktopBefore;unknown(value)
    }
    func testDuplicateCGNumbersRefuse() {
        var value = fixture();value.desktopBefore.append(value.desktopBefore[0]);value.desktopAfter = value.desktopBefore;unknown(value)
    }
    func testUnreportedSameGeometryCannotBorrowNormalSource() {
        var value = fixture();value.desktopBefore.append(.init(id: 43, pid: 710, frame: a));value.desktopAfter = value.desktopBefore;unknown(value)
    }
    func testOffscreenHelperWindowsGrantNothing() throws {
        var value = fixture();value.desktopBefore.append(.init(id: 43, pid: 710, frame: CGRect(x: 0, y: 0, width: 1, height: 1), onScreen: false));value.desktopAfter = value.desktopBefore
        let accepted = try proof(value)
        XCTAssertEqual(Set(accepted.admittedWindows.keys), [42])
        XCTAssertFalse(accepted.permits(context(CGRect(x: 0, y: 0, width: 1, height: 1)), windowID: 43, now: 10.2))
    }
    func testSameBoundsKnownNormalMultiplicityDoesNotUseTitleOrIDEquality() throws {
        var value = fixture();value.sourceIDsBefore.append(Data("9900".utf8));value.sourceIDsAfter = value.sourceIDsBefore
        value.modes.append(.normal);value.bounds.append(a);value.visible.append(true)
        value.desktopBefore.append(.init(id: 43, pid: 710, frame: a, onScreen: false));value.desktopAfter = value.desktopBefore
        let accepted = try proof(value)
        XCTAssertEqual(Set(accepted.admittedWindows.keys), [42,43])
        XCTAssertTrue(accepted.permits(context(), now: 10.2))
    }
    func testHiddenSourceAndNonstandardLayerDoNotAuthorizePixels() {
        var value = fixture();value.visible = [false];unknown(value)
        value = fixture();value.desktopBefore[0].layer = 1;value.desktopAfter = value.desktopBefore;unknown(value)
    }
    func testOtherUnmatchedWindowCannotBeAuthorizedByAValidOne() throws {
        var value = fixture();value.desktopBefore.append(.init(id: 43, pid: 710, frame: b));value.desktopAfter = value.desktopBefore
        let accepted = try proof(value)
        XCTAssertTrue(accepted.permits(context(), windowID: 42, now: 10.2))
        XCTAssertFalse(accepted.permits(context(b), windowID: 43, now: 10.2))
    }
    func testProofMustMatchCurrentProcessStartAndGeometry() throws {
        let accepted = try proof(fixture());var observed = context();observed.processLaunchedAt = nil
        XCTAssertFalse(accepted.permits(observed, windowID: 42, now: 10.2))
        observed = context();observed.pid += 1;XCTAssertFalse(accepted.permits(observed, windowID: 42, now: 10.2))
        observed = context(b);XCTAssertFalse(accepted.permits(observed, windowID: 42, now: 10.2))
    }
    func testWindowCountBoundsRefuseWithoutPartialFallback() {
        var value = fixture();value.modes = Array(repeating: .normal, count: 65);unknown(value)
        value = fixture();value.desktopBefore = (1...257).map { .init(id: UInt32($0), pid: 710, frame: a) };value.desktopAfter = value.desktopBefore;unknown(value)
    }
}
