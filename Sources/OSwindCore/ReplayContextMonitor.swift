import AppKit
import ApplicationServices

/// Session/identity checks are cheap enough for the replay supervisor. Keeping
/// a stream binding alive is not permission to recognize or retain a frame:
/// every frame still needs fresh complete AX observations around its OCR.
@MainActor struct ReplayContextEnvironment {
    var available: (Bool) -> Bool = { targeted in
        !SessionState.locked && CGPreflightScreenCaptureAccess() &&
            (targeted || NativeInputActivity.secondsSinceLastInput()<=120)
    }
    var idleSeconds:()->Double = {NativeInputActivity.secondsSinceLastInput()}
    var identityCurrent: (WindowContext,String?) -> Bool = {
        AccessibilityContext.identityCurrent($0,targetBundleID:$1)
    }
    var read: (String?) async -> WindowContext? = {
        await AccessibilityContext.read(targetBundleID:$0)
    }
    var binding: (String?) async -> WindowContext? = {
        await AccessibilityContext.readBinding(targetBundleID:$0)
    }
}

@MainActor final class ReplayContextMonitor {
    private let target:String?
    private let environment:ReplayContextEnvironment
    private let reads:AccessibilityReadSession
    private let bindings:AccessibilityReadSession
    private let manualRequest:Bool
    var inactivity:CaptureInactivity
    convenience init(target:String?,inactivity:CaptureInactivity = .pause,manualRequest:Bool=false) {self.init(target:target,environment:ReplayContextEnvironment(),inactivity:inactivity,manualRequest:manualRequest)}
    init(target:String?,environment:ReplayContextEnvironment,inactivity:CaptureInactivity = .pause,manualRequest:Bool=false) {
        self.target=target;self.environment=environment;self.inactivity=inactivity;self.manualRequest=manualRequest
        reads=AccessibilityReadSession(operation:environment.read)
        bindings=AccessibilityReadSession(operation:environment.binding)
    }
    var idleSeconds:Double {environment.idleSeconds()}
    var supervisionInterval:Double {!manualRequest && target==nil && inactivity == .continueReduced && idleSeconds>120 ? 5:0.5}
    var available:Bool {
        guard !Task.isCancelled else {return false}
        if target != nil || manualRequest || inactivity == .pause {return environment.available(target != nil || manualRequest)}
        // The Boolean bypasses only the native inactivity test. Session lock
        // and permission checks remain mandatory; unknown input age refuses.
        return inactivity.permits(idleSeconds) && environment.available(true)
    }

    /// This avoids repeated tree traversal while no new frame is delivered.
    /// Only focused-window metadata is observed. URL, tree text and secure-field
    /// state are NOT inferred: fresh() must independently admit each frame.
    func canKeepBinding(_ context:WindowContext?,intervalUnchanged:Bool) async -> Bool {
        guard available,intervalUnchanged,let context else {return false}
        guard environment.identityCurrent(context,target) else {return false}
        let observed=await bindings.read(target)
        guard available,let observed,environment.identityCurrent(observed,target) else {return false}
        return Self.bindingKey(context)==Self.bindingKey(observed)
    }
    func fresh(policy:PrivacyPolicy) async -> WindowContext? {
        guard available else {return nil}
        let context=await reads.read(target)
        guard available,let context,environment.identityCurrent(context,target),
              !context.secure,context.bundle != Bundle.main.bundleIdentifier,
              context.bundle != "com.oswind.desktop",
              context.captureExclusion(policy:policy)==nil else {return nil}
        return context
    }
    func cancel(){reads.cancel();bindings.cancel()}
    private static func bindingKey(_ context:WindowContext)->String {
        [String(context.pid),context.bundle,context.processLaunchedAt.map {String($0.timeIntervalSince1970)} ?? "",context.title,context.bounds.map {NSStringFromRect($0)} ?? ""].joined(separator:"\u{0}")
    }
    static func key(_ context:WindowContext)->String {
        [String(context.pid),context.bundle,context.processLaunchedAt.map {String($0.timeIntervalSince1970)} ?? "",context.title,context.url ?? "",context.bounds.map {NSStringFromRect($0)} ?? ""].joined(separator:"\u{0}")
    }
}
