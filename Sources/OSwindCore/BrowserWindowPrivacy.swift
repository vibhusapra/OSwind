import Foundation
import CoreGraphics

/// Ephemeral browser observations never become stored or transported authority.
enum BrowserPrivacyIssue: Sendable {
    case unsupported, permission, unavailable, changed, ambiguous, expired
}

struct BrowserProcessIdentity: Equatable, Sendable {
    var pid: Int32
    var bundle: String
    var launchedAt: Date
}

struct BrowserDesktopWindow: Equatable, Sendable {
    var id: UInt32
    var pid: Int32
    var frame: CGRect
    var layer: Int = 0
    var onScreen: Bool = true
}

enum BrowserWindowMode: Sendable { case normal, incognito, unknown }

struct BrowserWindowObservation: Sendable {
    var before: BrowserProcessIdentity
    var after: BrowserProcessIdentity
    var signatureTrusted: Bool
    var sourceIDsBefore: [Data]
    var sourceIDsAfter: [Data]
    var modes: [BrowserWindowMode]
    var bounds: [CGRect]
    var visible: [Bool]
    var desktopBefore: [BrowserDesktopWindow]
    var desktopAfter: [BrowserDesktopWindow]
    var startedAt: Double
    var finishedAt: Double
}

enum BrowserPrivacyClock {
    private static let origin = ContinuousClock.now
    static func now() -> Double {
        let origin = Self.origin
        let duration = origin.duration(to: .now).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }
}

struct BrowserWindowProof: Sendable {
    let process: BrowserProcessIdentity
    let issuedAt: Double
    let admittedWindows: [UInt32: CGRect]
    let desktopWindows: [BrowserDesktopWindow]

    func permits(_ context: WindowContext, windowID: UInt32? = nil,
                 now: Double = BrowserPrivacyClock.now()) -> Bool {
        guard context.pid == process.pid, context.bundle == process.bundle,
              context.processLaunchedAt == process.launchedAt,
              now.isFinite, now >= issuedAt, now - issuedAt <= 2,
              let bounds = context.bounds, BrowserWindowPrivacy.valid(bounds) else { return false }
        if let windowID { return admittedWindows[windowID] == bounds }
        // Accessible text has no public CG window number. Every physical
        // window at its exact geometry must have an admitted normal source.
        let matching = desktopWindows.filter { $0.frame == bounds }
        return !matching.isEmpty && matching.allSatisfy { admittedWindows[$0.id] == bounds }
    }
}

enum BrowserPrivacyEvidence: Sendable {
    case unknown(BrowserPrivacyIssue)
    case privateWindow(BrowserProcessIdentity)
    case regularWindows(BrowserWindowProof)
}

enum BrowserWindowPrivacy {
    static let maximumSourceWindows = 64
    static let maximumDesktopWindows = 256
    static let maximumReadSeconds = 0.5

    static func valid(_ frame: CGRect) -> Bool {
        [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite) &&
        abs(frame.minX) <= 10_000_000 && abs(frame.minY) <= 10_000_000 &&
        frame.width > 0 && frame.height > 0 && frame.width <= 100_000 && frame.height <= 100_000
    }

    static func admit(_ observation: BrowserWindowObservation) -> BrowserPrivacyEvidence {
        let process = observation.before
        guard observation.signatureTrusted, process.pid > 0,
              process.bundle == "com.google.Chrome", process.launchedAt.timeIntervalSinceReferenceDate.isFinite,
              process == observation.after else { return .unknown(.changed) }
        guard (1...maximumSourceWindows).contains(observation.modes.count) else { return .unknown(.unavailable) }
        // A verified process reporting private mode can only suppress capture.
        // It cannot grant access, even when other window metadata is changing.
        if observation.modes.contains(where: { if case .incognito = $0 { return true }; return false }) {
            return .privateWindow(process)
        }
        guard observation.modes.allSatisfy({ if case .normal = $0 { return true }; return false }) else {
            return .unknown(.unavailable)
        }
        guard observation.startedAt.isFinite, observation.finishedAt.isFinite,
              observation.startedAt >= 0, observation.finishedAt >= observation.startedAt,
              observation.finishedAt - observation.startedAt <= maximumReadSeconds else { return .unknown(.expired) }
        let ids = observation.sourceIDsBefore
        guard ids.count == observation.modes.count, observation.sourceIDsAfter == ids,
              observation.bounds.count == ids.count, observation.visible.count == ids.count,
              ids.allSatisfy({ !$0.isEmpty && $0.count <= 64 }), Set(ids).count == ids.count,
              observation.bounds.allSatisfy(valid) else { return .unknown(.changed) }

        func checked(_ windows: [BrowserDesktopWindow]) -> [UInt32: BrowserDesktopWindow]? {
            guard windows.count <= maximumDesktopWindows else { return nil }
            var result = [UInt32: BrowserDesktopWindow]()
            for window in windows {
                guard window.id > 0, window.pid == process.pid, valid(window.frame), result[window.id] == nil else { return nil }
                result[window.id] = window
            }
            return result
        }
        guard let before = checked(observation.desktopBefore), let after = checked(observation.desktopAfter),
              before == after else { return .unknown(.changed) }

        struct Group { var frame: CGRect; var count: Int; var visible: Bool }
        var groups = [Group]()
        for (index, frame) in observation.bounds.enumerated() {
            if let group = groups.firstIndex(where: { $0.frame == frame }) {
                groups[group].count += 1
                groups[group].visible = groups[group].visible && observation.visible[index]
            } else { groups.append(Group(frame: frame, count: 1, visible: observation.visible[index])) }
        }
        var admitted = [UInt32: CGRect]()
        for group in groups where group.visible {
            // Chrome also owns offscreen menu/helper windows. They grant
            // nothing. A source geometry needs exactly its number of physical
            // windows; an extra same-bounds window makes this group unknown.
            let matching = observation.desktopAfter.filter { $0.frame == group.frame }
            guard matching.count == group.count, matching.allSatisfy({ $0.layer == 0 }) else { continue }
            for window in matching { admitted[window.id] = group.frame }
        }
        guard !admitted.isEmpty else { return .unknown(.ambiguous) }
        return .regularWindows(BrowserWindowProof(process: process, issuedAt: observation.finishedAt,
                                                  admittedWindows: admitted, desktopWindows: observation.desktopAfter))
    }
}


extension WindowContext {
    /// Live capture only. Stored/imported records cannot supply ephemeral proof.
    func captureExclusion(policy: PrivacyPolicy, title override: String? = nil,
                          windowID: UInt32? = nil, browser overrideBrowser: Bool? = nil) -> String? {
        let browser = self.browser || (overrideBrowser ?? false)
        if browser, case .privateWindow(let process) = browserPrivacy,
           process.pid == pid, process.bundle == bundle, process.launchedAt == processLaunchedAt {
            return "Private browser window · capture skipped"
        }
        if let reason = policy.exclusion(app: bundle, title: override ?? title, url: url, isBrowser: browser) { return reason }
        guard browser, policy.requireBrowserPrivacyProof else { return nil }
        if case .regularWindows(let proof) = browserPrivacy, proof.permits(self, windowID: windowID) { return nil }
        if case .unknown(.permission) = browserPrivacy { return "Browser privacy access required · set up Chrome in Privacy settings" }
        return "Browser window could not be verified · capture skipped"
    }
}


/// A web URL-handler declaration can only expand live privacy suppression.
/// It never grants normal-window proof and is not consulted per stored row.
enum BrowserAppCapability {
    static func declaresWebBrowsing(_ declarations: Any?) -> Bool {
        guard let entries = declarations as? [[String: Any]], entries.count <= 64 else { return false }
        return entries.contains { entry in
            guard let schemes = entry["CFBundleURLSchemes"] as? [String], schemes.count <= 64 else { return false }
            return schemes.contains { ["http", "https"].contains($0.lowercased()) }
        }
    }
}
