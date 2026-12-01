import AppKit
import Carbon
import CoreGraphics
import Security

enum BrowserAppleEventProperty: String, CaseIterable {
    case identities = "ID  ", modes = "mode", bounds = "pbnd", visible = "pvis"
}

enum BrowserPrivacyReadError: Error {
    case status(OSStatus), malformed, expired, changed
}

struct BrowserPrivacyReadBudget {
    let deadline: Double
    var now: () -> Double = BrowserPrivacyClock.now
    var cancelled: () -> Bool = { Task.isCancelled }

    init(seconds: Double = BrowserWindowPrivacy.maximumReadSeconds,
         now: @escaping () -> Double = BrowserPrivacyClock.now,
         cancelled: @escaping () -> Bool = { Task.isCancelled }) {
        self.now = now; self.cancelled = cancelled
        let duration = seconds.isFinite && seconds > 0 ? min(seconds, BrowserWindowPrivacy.maximumReadSeconds) : 0
        deadline = now() + duration
    }
    func ticks() throws -> Int {
        let current = now()
        guard !cancelled(), current.isFinite, current >= 0, deadline.isFinite, current < deadline else { throw BrowserPrivacyReadError.expired }
        return Int(max(1, min(30, ceil((deadline - current) * 60))))
    }
}

enum BrowserAppleEventRequest {
    static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
    static func checked<T: BinaryInteger>(_ status: T) throws {
        if status != 0 { throw BrowserPrivacyReadError.status(OSStatus(status)) }
    }
    /// Construct only a PID-addressed read. Construction has no IPC or consent.
    static func make(pid: Int32, property: BrowserAppleEventProperty) throws -> NSAppleEventDescriptor {
        guard pid > 0 else { throw BrowserPrivacyReadError.malformed }
        var pid = pid, ordinal = FourCharCode(kAEAll)
        var target = AEDesc(), container = AEDesc(), all = AEDesc(), windows = AEDesc()
        var key = AEDesc(), selection = AEDesc(), event = AppleEvent()
        defer {
            AEDisposeDesc(&target); AEDisposeDesc(&container); AEDisposeDesc(&all)
            AEDisposeDesc(&windows); AEDisposeDesc(&key); AEDisposeDesc(&selection); AEDisposeDesc(&event)
        }
        try checked(AECreateDesc(DescType(typeKernelProcessID), &pid, MemoryLayout<Int32>.size, &target))
        try checked(AECreateDesc(DescType(typeNull), nil, 0, &container))
        // "every" is an absolute ordinal, not an ordinary enumeration.
        try checked(AECreateDesc(DescType(typeAbsoluteOrdinal), &ordinal, MemoryLayout<FourCharCode>.size, &all))
        try checked(CreateObjSpecifier(DescType(code("cwin")), &container, DescType(formAbsolutePosition), &all, false, &windows))
        let propertyCode = NSAppleEventDescriptor(typeCode: code(property.rawValue))
        try checked(AEDuplicateDesc(propertyCode.aeDesc, &key))
        try checked(CreateObjSpecifier(DescType(typeProperty), &windows, DescType(formPropertyID), &key, false, &selection))
        try checked(AECreateAppleEvent(AEEventClass(kAECoreSuite), AEEventID(kAEGetData), &target,
                                      AEReturnID(kAutoGenerateReturnID), AETransactionID(kAnyTransactionID), &event))
        try checked(AEPutParamDesc(&event, AEKeyword(keyDirectObject), &selection))
        let result = withUnsafePointer(to: &event) { NSAppleEventDescriptor(aeDescNoCopy: $0) }
        event = AppleEvent()
        return result
    }
}

enum BrowserAppleEventValues {
    static func list(_ value: NSAppleEventDescriptor) throws -> [NSAppleEventDescriptor] {
        guard value.descriptorType == DescType(typeAEList),
              (1...BrowserWindowPrivacy.maximumSourceWindows).contains(value.numberOfItems) else { throw BrowserPrivacyReadError.malformed }
        return try (1...value.numberOfItems).map {
            guard let item = value.atIndex($0) else { throw BrowserPrivacyReadError.malformed }
            return item
        }
    }
    static func text(_ value: NSAppleEventDescriptor) throws -> String {
        guard [DescType(typeUnicodeText), DescType(typeUTF8Text), DescType(typeChar)].contains(value.descriptorType),
              value.data.count <= 256, let text = value.stringValue, text.utf8.count <= 64 else { throw BrowserPrivacyReadError.malformed }
        return text
    }
    static func identities(_ value: NSAppleEventDescriptor) throws -> [Data] {
        try list(value).map {
            let text = try text($0), bytes = Data(text.utf8)
            guard !bytes.isEmpty, bytes.first != 48, bytes.allSatisfy({ (48...57).contains($0) }) else { throw BrowserPrivacyReadError.malformed }
            return bytes
        }
    }
    static func modes(_ value: NSAppleEventDescriptor) throws -> [BrowserWindowMode] {
        try list(value).map {
            switch try text($0) {
            case "normal": return .normal
            case "incognito": return .incognito
            default: return .unknown
            }
        }
    }
    static func visible(_ value: NSAppleEventDescriptor) throws -> [Bool] {
        try list(value).map {
            switch $0.descriptorType {
            case DescType(typeTrue) where $0.data.isEmpty: return true
            case DescType(typeFalse) where $0.data.isEmpty: return false
            case DescType(typeBoolean) where $0.data.count == 1 && $0.data[0] <= 1: return $0.data[0] == 1
            default: throw BrowserPrivacyReadError.malformed
            }
        }
    }
    static func bounds(_ value: NSAppleEventDescriptor) throws -> [CGRect] {
        try list(value).map {
            guard $0.descriptorType == DescType(typeQDRectangle), $0.data.count == 8 else { throw BrowserPrivacyReadError.malformed }
            let data = $0.data
            // AE exposes native-order QD rectangle words. Both macOS 14+
            // architectures are little endian; coordinates remain signed.
            func word(_ offset: Int) -> CGFloat {
                CGFloat(Int16(bitPattern: UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)))
            }
            let top = word(0), left = word(2), bottom = word(4), right = word(6)
            let frame = CGRect(x: left, y: top, width: right - left, height: bottom - top)
            guard BrowserWindowPrivacy.valid(frame) else { throw BrowserPrivacyReadError.malformed }
            return frame
        }
    }
}

enum NativeBrowserWindowPrivacy {
    private static let chromeRequirement = "identifier \"com.google.Chrome\" and anchor apple generic and certificate leaf[subject.OU] = \"EQHXZ8M8AV\""

    static func declaresWebBrowsing(pid: Int32, bundle: String) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == bundle,
              let url = app.bundleURL, let installed = Bundle(url: url) else { return false }
        return BrowserAppCapability.declaresWebBrowsing(installed.object(forInfoDictionaryKey: "CFBundleURLTypes"))
    }
    static func current(_ identity: BrowserProcessIdentity) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: identity.pid), !app.isTerminated else { return false }
        return app.bundleIdentifier == identity.bundle && app.launchDate == identity.launchedAt
    }
    /// Validate the running image on each read; no persistent signer or mode cache.
    static func trusted(_ identity: BrowserProcessIdentity) -> Bool {
        guard identity.bundle == "com.google.Chrome", current(identity) else { return false }
        var requirement: SecRequirement?, code: SecCode?
        let flags = SecCSFlags(rawValue: 0)
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: identity.pid)] as CFDictionary
        guard SecRequirementCreateWithString(chromeRequirement as CFString, flags, &requirement) == errSecSuccess,
              SecCodeCopyGuestWithAttributes(nil, attributes, flags, &code) == errSecSuccess,
              let requirement, let code else { return false }
        return SecCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
    static func permission(pid: Int32, ask: Bool = false) -> OSStatus {
        guard pid > 0 else { return OSStatus(paramErr) }
        var pid = pid, target = AEDesc(); defer { AEDisposeDesc(&target) }
        let status = AECreateDesc(DescType(typeKernelProcessID), &pid, MemoryLayout<Int32>.size, &target)
        guard status == noErr else { return OSStatus(status) }
        return AEDeterminePermissionToAutomateTarget(&target, AEEventClass(kAECoreSuite), AEEventID(kAEGetData), ask)
    }
    private static func query(_ property: BrowserAppleEventProperty, identity: BrowserProcessIdentity,
                              budget: BrowserPrivacyReadBudget) throws -> NSAppleEventDescriptor {
        guard current(identity) else { throw BrowserPrivacyReadError.changed }
        let ticks = try budget.ticks(), event = try BrowserAppleEventRequest.make(pid: identity.pid, property: property)
        var reply = AppleEvent(); defer { AEDisposeDesc(&reply) }
        try BrowserAppleEventRequest.checked(AESendMessage(event.aeDesc, &reply,
            AESendMode(kAEWaitReply | kAENeverInteract | kAEDoNotPromptForUserConsent | kAEDontRecord), ticks))
        guard AEGetDescDataSize(&reply) <= 65_536 else { throw BrowserPrivacyReadError.malformed }
        let result = withUnsafePointer(to: &reply) { NSAppleEventDescriptor(aeDescNoCopy: $0) }; reply = AppleEvent()
        if let error = result.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber)), error.int32Value != 0 {
            throw BrowserPrivacyReadError.status(error.int32Value)
        }
        guard current(identity), let value = result.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { throw BrowserPrivacyReadError.changed }
        _ = try budget.ticks()
        return value
    }
    private static func desktopWindows(pid: Int32) throws -> [BrowserDesktopWindow] {
        guard let raw = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              raw.count <= 8192 else { throw BrowserPrivacyReadError.malformed }
        var result = [BrowserDesktopWindow]()
        for window in raw {
            guard let owner = window[kCGWindowOwnerPID as String] as? NSNumber else { throw BrowserPrivacyReadError.malformed }
            guard owner.int64Value == Int64(pid) else { continue }
            guard result.count < BrowserWindowPrivacy.maximumDesktopWindows,
                  let number = window[kCGWindowNumber as String] as? NSNumber,
                  number.int64Value > 0, number.int64Value <= Int64(UInt32.max),
                  let layer = window[kCGWindowLayer as String] as? NSNumber,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let x = bounds["X"] as? NSNumber, let y = bounds["Y"] as? NSNumber,
                  let width = bounds["Width"] as? NSNumber, let height = bounds["Height"] as? NSNumber else { throw BrowserPrivacyReadError.malformed }
            let frame = CGRect(x: x.doubleValue, y: y.doubleValue, width: width.doubleValue, height: height.doubleValue)
            guard BrowserWindowPrivacy.valid(frame) else { throw BrowserPrivacyReadError.malformed }
            result.append(.init(id: number.uint32Value, pid: pid, frame: frame, layer: layer.intValue,
                                onScreen: (window[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false))
        }
        return result
    }
    static func read(_ context: WindowContext) -> BrowserPrivacyEvidence {
        guard !Task.isCancelled, context.bundle == "com.google.Chrome", let launchedAt = context.processLaunchedAt else { return .unknown(.unsupported) }
        let identity = BrowserProcessIdentity(pid: context.pid, bundle: context.bundle, launchedAt: launchedAt)
        let started = BrowserPrivacyClock.now(), budget = BrowserPrivacyReadBudget()
        guard trusted(identity) else { return .unknown(.unavailable) }
        do {
            try BrowserAppleEventRequest.checked(permission(pid: identity.pid))
            _ = try budget.ticks()
            let before = try desktopWindows(pid: identity.pid)
            let ids = try BrowserAppleEventValues.identities(query(.identities, identity: identity, budget: budget))
            let modes = try BrowserAppleEventValues.modes(query(.modes, identity: identity, budget: budget))
            if modes.contains(where: { if case .incognito = $0 { return true }; return false }) {
                return trusted(identity) ? .privateWindow(identity) : .unknown(.changed)
            }
            let visible = try BrowserAppleEventValues.visible(query(.visible, identity: identity, budget: budget))
            let bounds = try BrowserAppleEventValues.bounds(query(.bounds, identity: identity, budget: budget))
            let afterIDs = try BrowserAppleEventValues.identities(query(.identities, identity: identity, budget: budget))
            let after = try desktopWindows(pid: identity.pid)
            guard trusted(identity), !Task.isCancelled else { return .unknown(.changed) }
            return BrowserWindowPrivacy.admit(.init(before: identity, after: identity, signatureTrusted: true,
                sourceIDsBefore: ids, sourceIDsAfter: afterIDs, modes: modes, bounds: bounds, visible: visible,
                desktopBefore: before, desktopAfter: after, startedAt: started, finishedAt: BrowserPrivacyClock.now()))
        } catch BrowserPrivacyReadError.status(let status) where status == -1743 || status == -1744 {
            return .unknown(.permission)
        } catch BrowserPrivacyReadError.expired { return .unknown(.expired) }
        catch BrowserPrivacyReadError.changed { return .unknown(.changed) }
        catch { return .unknown(.unavailable) }
    }
}


public enum BrowserPrivacySetup {
    /// Explicit setup only. Unattended readers always pass ask:false.
    @MainActor public static func requestChromeAccess() async -> String {
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == "com.google.Chrome" && !$0.isTerminated }
        let front = NSWorkspace.shared.frontmostApplication
        let selected = running.first { $0.processIdentifier == front?.processIdentifier } ?? (running.count == 1 ? running.first : nil)
        guard let selected, let launched = selected.launchDate else { return "Open Chrome and bring it forward, then try again." }
        let identity = BrowserProcessIdentity(pid: selected.processIdentifier, bundle: "com.google.Chrome", launchedAt: launched)
        return await Task.detached(priority: .utility) {
            guard NativeBrowserWindowPrivacy.trusted(identity) else { return "A supported signed Google Chrome process is unavailable." }
            switch NativeBrowserWindowPrivacy.permission(pid: identity.pid, ask: true) {
            case 0: return "Chrome privacy access is available. Each captured window is still checked."
            case -1743: return "Chrome access is off. Enable it for OSwind in macOS Automation settings."
            default: return "Chrome access could not be confirmed. Capture remains subject to your privacy rules."
            }
        }.value
    }
}
