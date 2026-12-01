import Foundation
import CoreGraphics
@testable import OSwindCore

/// Fresh owned metadata for capture lifecycle tests. This goes through the
/// production matcher and is never used by the native reader or the app.
enum OwnedBrowserContext {
    static let windowID: UInt32 = 42
    static let launchedAt = Date(timeIntervalSince1970:100)
    static func refreshed(_ value: WindowContext?) -> WindowContext? {
        guard var value else { return nil }
        value.processLaunchedAt = launchedAt
        guard value.bundle == "com.google.Chrome", value.pid == 8123, let bounds = value.bounds else { return value }
        let process = BrowserProcessIdentity(pid:value.pid,bundle:value.bundle,launchedAt:launchedAt)
        let desktop = BrowserDesktopWindow(id:windowID,pid:value.pid,frame:bounds)
        let now = BrowserPrivacyClock.now()
        value.browserPrivacy = BrowserWindowPrivacy.admit(.init(before:process,after:process,signatureTrusted:true,
            sourceIDsBefore:[Data("owned-window".utf8)],sourceIDsAfter:[Data("owned-window".utf8)],modes:[.normal],
            bounds:[bounds],visible:[true],desktopBefore:[desktop],desktopAfter:[desktop],startedAt:now,finishedAt:now))
        return value
    }
}
