import XCTest
import AppKit
import SwiftUI
import OSwindCore
@testable import OSwind

@MainActor final class CaptureInactivitySetupTests:XCTestCase {
    private func withModel(_ body:(AppModel,URL)async throws->Void)async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-inactivity-setup-"+UUID().uuidString)
        var settings=AppSettings();settings.automaticMaintenance=false;try settings.save(root:root)
        let app=try AppModel(root:root,startServices:false)
        do {try await body(app,root);app.prepareForLibrarySwitch();await app.cancelExternalWorkAndWait();try app.store.close();try FileManager.default.removeItem(at:root)}
        catch {app.prepareForLibrarySwitch();await app.cancelExternalWorkAndWait();try? app.store.close();try? FileManager.default.removeItem(at:root);throw error}
    }
    func testSavedInactivityBindingReachesEveryDesktopModeWithoutStartingCaptureOrAudio()async throws {
        try await withModel {app,root in
            XCTAssertEqual(app.settings.captureInactivity,.pause)
            for mode in VisualCaptureMode.allCases {
                app.settings.visualCaptureMode=mode
                for policy in CaptureInactivity.allCases {
                    app.settings.captureInactivity=policy
                    XCTAssertEqual(AppSettings.load(root:root).captureInactivity,policy);XCTAssertEqual(app.capture.settings.captureInactivity,policy)
                    XCTAssertFalse(app.capture.running);XCTAssertFalse(app.audio.running);XCTAssertEqual(try app.store.stats().count,0)
                }
            }
        }
    }
    func testFailedSaveReportsErrorAndNeverFollowsPolicySymlinkOrStartsCapture()async throws {
        try await withModel {app,root in
            let file=root.appendingPathComponent("settings.json"),copy=root.appendingPathComponent("owned-settings-copy.json"),bytes=try Data(contentsOf:file)
            try FileManager.default.moveItem(at:file,to:copy);try FileManager.default.createSymbolicLink(at:file,withDestinationURL:copy)
            app.settings.captureInactivity = .continueReduced
            XCTAssertNotNil(app.errorMessage);XCTAssertFalse(app.capture.running);XCTAssertEqual(try Data(contentsOf:copy),bytes);XCTAssertEqual(try app.store.stats().count,0)
        }
    }
    func testRenderInactivityChoicesInBothAppearancesAndWindowWidths()async throws {
        guard let path=ProcessInfo.processInfo.environment["OSWIND_CAPTURE_INACTIVITY_UI_DIR"] else {throw XCTSkip("Explicit owned inactivity settings component output required")}
        let root=URL(fileURLWithPath:path);try Paths.ensure(root)
        for policy in CaptureInactivity.allCases {for dark in [false,true] {for width in [480.0,720] {
            let size=NSSize(width:width,height:280)
            let view=NSHostingView(rootView:Form {CaptureInactivitySettingsView(inactivity:.constant(policy))}.formStyle(.grouped).frame(width:size.width,height:size.height).preferredColorScheme(dark ? .dark:.light))
            let window=NSWindow(contentRect:.init(origin:.zero,size:size),styleMask:[.titled],backing:.buffered,defer:false);window.isReleasedWhenClosed=false;window.appearance=NSAppearance(named:dark ? .darkAqua:.aqua);window.contentView=view
            defer {window.contentView=nil;window.close()}
            view.layoutSubtreeIfNeeded();window.displayIfNeeded();try await Task.sleep(for:.milliseconds(250));view.layoutSubtreeIfNeeded();window.displayIfNeeded()
            let bitmap=try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:view.bounds));view.cacheDisplay(in:view.bounds,to:bitmap)
            let bytes=try XCTUnwrap(bitmap.representation(using:.png,properties:[:]));XCTAssertGreaterThan(bytes.count,3000)
            try bytes.write(to:root.appendingPathComponent("\(policy.rawValue)-\(dark ? "dark":"light")-\(Int(width)).png"),options:.withoutOverwriting)
        }}}
    }
}
