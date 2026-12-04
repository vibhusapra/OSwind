import Combine
import AppKit
import ScreenCaptureKit
import Vision
import ImageIO
import CryptoKit
import UniformTypeIdentifiers
import ApplicationServices

public struct WindowContext: Sendable {
    public var app: String
    public var bundle: String
    public var pid: pid_t
    public var title: String
    public var url: String?
    public var accessibilityText: String
    public var secure: Bool
    public var bounds: CGRect? = nil
    var processLaunchedAt: Date? = nil
    var declaredBrowserRole = false
    var browserPrivacy: BrowserPrivacyEvidence = .unknown(.unsupported)
    public static func isBrowser(bundle:String)->Bool { ["safari", "chrome", "firefox", "arc", "brave", "edge", "vivaldi", "orion"].contains { bundle.lowercased().contains($0) } }
    public var browser: Bool {declaredBrowserRole || Self.isBrowser(bundle:bundle)}
}
public enum SessionState {
    public static var locked: Bool {
        guard let dictionary = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return dictionary["CGSSessionScreenIsLocked"] as? Bool == true || dictionary[kCGSessionOnConsoleKey as String] as? Bool == false
    }
}
public struct CaptureMetrics: Sendable {
    public var saved = 0, unchanged = 0, coalesced = 0, excluded = 0, idle = 0, errors = 0
    public var lastLatencyMS = 0.0
    public init() {}
}
@MainActor public final class CaptureController: ObservableObject {
    @Published public private(set) var running = false
    @Published public private(set) var status = "Paused"
    @Published public private(set) var metrics = CaptureMetrics()
    public var settings: AppSettings {
        didSet {
            guard settings.profile != oldValue.profile || settings.captureInactivity != oldValue.captureInactivity || settings.visualCaptureMode != oldValue.visualCaptureMode || settings.allDisplays != oldValue.allDisplays || settings.snapshotRegions != oldValue.snapshotRegions || settings.privacy != oldValue.privacy else {replay?.settings=settings;return}
            epoch=UUID(); replayGate.invalidate();replayGate=ReplayCommitGate()
            cancelSnapshotWork()
            if running { replay?.stop(discard:true);replay=nil;timer?.invalidate();configureMode() }
            else if let previousIssue=captureScopeIssue(for:oldValue),status==previousIssue {
                status=captureScopeIssue ?? "Paused"
            }
        }
    }
    private let producerTasks=LibraryProducerTasks()
    private var replayDelay:Task<Void,Error>?
    private var replay:ReplayCaptureSession?
    private var replayGate=ReplayCommitGate()
    public var onCapture: ((Memory) -> Void)?
    public var onObservation:((Memory)->Void)?
    private let store: MemoryStore
    private let embedder: LocalEmbedder
    private let snapshots:SnapshotCaptureEnvironment
    private var snapshotContextWorker:Task<WindowContext?,Never>?
    private var snapshotWorker:Task<PreparedSnapshot,Error>?
    private var snapshotPassages:Task<Void,Error>?
    private var textReservationWorker:Task<AccessibilityCaptureReservation,Error>?
    private var textPreparationWorker:Task<PreparedTextObservation,Error>?
    private var textCommitWorker:Task<Memory,Error>?
    private var textGate=ReplayCommitGate()
    private var lastTextCapture:TextObservationCursor?
    private func cancelSnapshotWork(){snapshotVisit.interrupt();snapshotSignatureWorker?.cancel();snapshotDuplicates.removeAll();replayDelay?.cancel();snapshotContextWorker?.cancel();snapshotWorker?.cancel();snapshotPassages?.cancel();textReservationWorker?.cancel();textPreparationWorker?.cancel();textCommitWorker?.cancel();textGate.invalidate();textGate=ReplayCommitGate();lastTextCapture=nil;lastInactiveAttempt=nil}
    private var timer: Timer?
    private var observers = [AnyCancellable]()
    private var busy = false
    private var epoch = UUID()
    private var suspended = false
    private var snapshotDuplicates=SnapshotDuplicateCache()
    private var snapshotSignatureWorker:Task<(SnapshotDuplicateSignature?,SnapshotReuse?),Error>?
    private var snapshotVisit=SnapshotVisitTracker()
    private var lastCapture = Date.distantPast
    private var lastInactiveAttempt:TimeInterval?
    public convenience init(store: MemoryStore, embedder: LocalEmbedder, settings: AppSettings) {self.init(store:store,embedder:embedder,settings:settings,snapshots:SnapshotCaptureEnvironment(),workspaceNotifications:NSWorkspace.shared.notificationCenter)}
    init(store: MemoryStore, embedder: LocalEmbedder, settings: AppSettings,snapshots:SnapshotCaptureEnvironment,workspaceNotifications:NotificationCenter=NotificationCenter()) {
        self.store = store; self.embedder = embedder; self.settings = settings;self.snapshots=snapshots
        let center = workspaceNotifications
        observers.append(center.publisher(for:NSWorkspace.didActivateApplicationNotification).sink { [weak self] _ in Task { @MainActor in guard let self,self.running else {return};self.snapshotVisit.interrupt();guard Date().timeIntervalSince(self.lastCapture)>1 else {return};await self.captureOnce() } })
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] { observers.append(center.publisher(for:name).sink { [weak self] _ in Task { @MainActor in self?.suspended = true; self?.epoch = UUID(); self?.cancelSnapshotWork();self?.status = "Sleeping / locked"; self?.replay?.stop(); self?.replay=nil } }) }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] { observers.append(center.publisher(for:name).sink { [weak self] _ in Task { @MainActor in self?.suspended = false; if let self,self.running {self.configureMode()} } }) }
    }
    public func start() {
        guard producerTasks.accepting,!running else {return}
        if let issue=captureScopeIssue {status=issue;return}
        if settings.visualCaptureMode == .accessibility {
            guard snapshots.accessibilityPermitted() else {status="Accessibility permission required for text-only capture";return}
        } else {guard snapshots.permitted() else {status="Screen Recording permission required";return}}
        snapshotVisit.interrupt();running=true;epoch=UUID();status="Listening for changes";configureMode()
    }
    private var noDisplaysSelected:Bool {settings.allDisplays && settings.snapshotRegions.selectedDisplays?.isEmpty==true}
    private var captureScopeIssue:String? {captureScopeIssue(for:settings)}
    private func captureScopeIssue(for settings:AppSettings)->String? {
        if settings.visualCaptureMode == .accessibility {
            do {try AccessibilityCaptureRecord.validateScope(settings)}catch {return error.localizedDescription}
            return nil
        }
        guard settings.snapshotRegions.valid else {return "Invalid capture area · choose a new area in Settings"}
        guard !(settings.allDisplays && settings.snapshotRegions.selectedDisplays?.isEmpty==true) else {return "No displays selected · choose a display in Settings"}
        return nil
    }
    private func configureMode() {
        // A rejected startup or a newly invalid scope is paused, not an armed
        // controller that can silently resume when settings are repaired.
        if let issue=captureScopeIssue {pause(discardReplay:true);status=issue;return}
        if settings.visualCaptureMode == .accessibility {
            replay?.stop();replay=nil;schedule();Task {await captureOnce()};return
        }
        if settings.visualCaptureMode == .replay && !settings.allDisplays && settings.snapshotRegions.focusedWindowCrop==nil {
            timer?.invalidate();timer=nil;replay?.stop();
            let session=ReplayCaptureSession(store:store,embedder:embedder,settings:settings,gate:replayGate,lifetime:producerTasks,onMemory:{[weak self] memory in guard let self else {return};self.metrics.saved+=1;self.onCapture?(memory)},onStatus:{[weak self] text in self?.status=text},onFailure:{[weak self] _ in self?.metrics.errors+=1})
            replay=session;session.start()
        } else {replay?.stop();replay=nil;schedule();Task {await captureOnce()}}
    }
    public func pause(discardReplay:Bool=false) { if discardReplay {replayGate.invalidate();replayGate=ReplayCommitGate()}; replay?.stop(discard:discardReplay);replay=nil; running = false; epoch = UUID();cancelSnapshotWork();timer?.invalidate(); timer = nil; status = "Paused" }
    /// Join late AX/frame/OCR/encoding work as well as its admission callback.
    /// Cancellation of a drain caller does not release unfinished producers.
    public func cancelAndWait()async {
        pause(discardReplay:true)
        await producerTasks.drain()
    }
    /// Explicit bounded replay, including a chosen app. Existing permissions
    /// only; never prompts or falls through to a different app when absent.
    public func captureReplay(seconds:Double,targetBundleID:String?=nil) async throws {
        guard producerTasks.accepting else {throw OSwindError.unavailable("Capture is stopping for its library")}
        let operation=producerTasks.begin();defer {producerTasks.finish(operation)}
        guard settings.visualCaptureMode != .accessibility else {throw OSwindError.invalid("Text-only mode cannot capture replay · select a pixel mode explicitly in Settings")}
        guard settings.snapshotRegions.valid else {throw OSwindError.invalid("Invalid capture area; choose a new area in Settings")}
        guard !settings.allDisplays else {throw OSwindError.invalid("Replay requires focused-window mode; turn off display capture first")}
        guard settings.snapshotRegions.focusedWindowCrop==nil else {throw OSwindError.invalid("Focused-window replay cannot use a crop; choose snapshots or clear the crop")}
        guard seconds.isFinite,seconds>=1,seconds<=120,!running,!busy,!suspended else {throw OSwindError.invalid("Replay requires 1–120 seconds and an idle controller")}
        guard !SessionState.locked,CGPreflightScreenCaptureAccess() else {throw OSwindError.unavailable("Replay needs an unlocked session and existing Screen Recording access")}
        let previousSaved=metrics.saved,previousErrors=metrics.errors
        busy=true;running=true;defer {busy=false;running=false;replay=nil}
        let session=ReplayCaptureSession(store:store,embedder:embedder,settings:settings,gate:replayGate,lifetime:producerTasks,targetBundleID:targetBundleID,manualRequest:true,onMemory:{[weak self] memory in self?.metrics.saved+=1;self?.onCapture?(memory)},onStatus:{[weak self] text in self?.status=text},onFailure:{[weak self] _ in self?.metrics.errors+=1})
        replay=session;session.start()
        let delay=Task {try await Task.sleep(nanoseconds:UInt64(seconds*1_000_000_000))};replayDelay=delay;defer {replayDelay=nil}
        do {try await withTaskCancellationHandler(operation:{try await delay.value},onCancel:{delay.cancel()})} catch {session.stop(discard:true);await session.waitUntilStopped();throw error}
        session.stop();await session.waitUntilStopped()
        guard metrics.errors==previousErrors else {throw OSwindError.unavailable("Replay encountered \(metrics.errors-previousErrors) errors: "+status)}
        guard metrics.saved>previousSaved else {throw OSwindError.unavailable("Replay saved no evidence: "+status)}
    }
    private func schedule() {
        timer?.invalidate(); let idle = snapshots.idleSeconds()
        let interval = settings.profile.effectiveInterval(lowPower:snapshots.lowPower(),thermalLimited:snapshots.thermalLimited(),idleSeconds:idle,inactivity:settings.captureInactivity) ?? 20
        let scheduledEpoch=epoch
        timer = snapshots.schedule(interval) { [weak self] in Task { @MainActor in
            guard let self,self.running,self.epoch==scheduledEpoch else {return}
            await self.captureOnce()
            guard self.running,self.epoch==scheduledEpoch else {return}
            self.schedule()
        } }
    }
    private enum ActivityAdmission {case allowed,throttled,rejected}
    private func activityAdmission(manual:Bool)->ActivityAdmission {
        guard !manual else {return .allowed}
        let idle=snapshots.idleSeconds()
        guard settings.captureInactivity.permits(idle) else {metrics.idle+=1;status="Idle · saving energy";return .rejected}
        guard idle>120 else {lastInactiveAttempt=nil;return .allowed}
        guard let interval=settings.profile.effectiveInterval(lowPower:snapshots.lowPower(),thermalLimited:snapshots.thermalLimited(),idleSeconds:idle,inactivity:settings.captureInactivity) else {return .rejected}
        let now=snapshots.uptime()
        guard now.isFinite,now>=0,lastInactiveAttempt.map({now >= $0}) ?? true else {metrics.idle+=1;status="Inactive · activity clock unavailable";return .rejected}
        if let previous=lastInactiveAttempt,now-previous<interval {metrics.idle+=1;status="Inactive · waiting for slower check";return .throttled}
        lastInactiveAttempt=now;return .allowed
    }
    private func readSnapshotContext(_ target:String?) async -> WindowContext? {
        let read=snapshots.context
        let worker=Task {await read(target)}
        snapshotContextWorker=worker;defer {snapshotContextWorker=nil}
        return await withTaskCancellationHandler {await worker.value} onCancel:{worker.cancel()}
    }
    private func snapshotCurrent(token:UUID,manual:Bool)->Bool {
        !Task.isCancelled && epoch==token && (running || manual) && !suspended && !snapshots.locked() && snapshots.permitted()
    }
    private func snapshotContext(_ original:WindowContext,token:UUID,manual:Bool,target:String?,windowID:UInt32?=nil) async -> WindowContext? {
        guard snapshotCurrent(token:token,manual:manual) else {return nil}
        let now=await readSnapshotContext(target)
        guard snapshotCurrent(token:token,manual:manual) else {return nil}
        guard let now,SnapshotContextBinding.matches(original,now),snapshots.identityCurrent(now,target),
              now.captureExclusion(policy:settings.privacy,windowID:windowID)==nil else {
            metrics.excluded+=1;status="Context changed · snapshot discarded";return nil
        }
        return now
    }
    public func captureOnce(manual: Bool = false, targetBundleID: String? = nil) async {
        guard producerTasks.accepting else {return}
        let operation=producerTasks.begin();defer {producerTasks.finish(operation)}
        guard settings.snapshotRegions.valid else {status="Invalid capture area · choose a new area in Settings";return}
        if settings.visualCaptureMode == .accessibility {await captureTextOnce(manual:manual,targetBundleID:targetBundleID);return}
        guard manual || settings.visualCaptureMode != .replay || settings.allDisplays || settings.snapshotRegions.focusedWindowCrop != nil else {return}
        guard targetBundleID==nil || !settings.allDisplays else {status="Targeted app capture requires focused-window mode";return}
        guard manual || targetBundleID == nil else { status = "Targeted app capture requires a manual request"; return }
        guard !noDisplaysSelected else {status="No displays selected · choose a display in Settings";return}
        guard !Task.isCancelled,!busy,!suspended,running || manual else {return}
        var completeVisit=false
        defer {if !completeVisit {snapshotVisit.interrupt()}}
        guard !snapshots.locked() else {status="Locked · capture suspended";return}
        guard snapshots.permitted() else {status="Screen Recording permission required";return}
        let activity=activityAdmission(manual:manual)
        guard activity == .allowed else {completeVisit=activity == .throttled;return}
        // Reserve the operation before the first suspension: pause, a settings
        // change and a second manual request must invalidate or defer this read.
        busy=true;defer {busy=false};let token=epoch,begin=Date();lastCapture=begin
        let initial=await readSnapshotContext(targetBundleID)
        guard snapshotCurrent(token:token,manual:manual) else {return}
        guard let context=initial,snapshots.identityCurrent(context,targetBundleID) else {status="Application context unavailable or busy";return}
        if context.bundle=="com.oswind.desktop" || context.bundle==Bundle.main.bundleIdentifier {status="OSwind window · skipped";return}
        if context.secure {metrics.excluded+=1;status="Protected text field · skipped";return}
        if let reason=context.captureExclusion(policy:settings.privacy) {metrics.excluded+=1;status=reason;return}
        do {
            let frames=try await snapshots.frames(settings,context)
            if frames.isEmpty {if epoch==token {status="Waiting for an eligible capture source"};return}
            let visit=snapshotVisit.begin(context,frames:frames)
            for frame in frames {
                if context.browser, settings.privacy.requireBrowserPrivacyProof, !settings.allDisplays, frame.windowID == nil {
                    metrics.excluded += 1;status = "Browser capture window unavailable · snapshot discarded";return
                }
                guard await snapshotContext(context,token:token,manual:manual,target:targetBundleID,windowID:frame.windowID) != nil else {return}
                let image=try await frame.capture()
                guard await snapshotContext(context,token:token,manual:manual,target:targetBundleID,windowID:frame.windowID) != nil else {return}
                guard try await frame.privacyStillMasked() else {metrics.excluded+=1;status="Source privacy changed · snapshot discarded";return}
                guard var captured=await snapshotContext(context,token:token,manual:manual,target:targetBundleID,windowID:frame.windowID) else {return}
                if !frame.includeAccessibilityText {captured.accessibilityText=""}
                let duplicateContext=SnapshotDuplicateContext(captured,frameTitle:frame.title,windowID:frame.windowID,includeAccessibilityText:frame.includeAccessibilityText)
                let previous=snapshotDuplicates.entry(frame.display),duplicateStore=store,makeSignature=snapshots.duplicateSignature
                let signatureWorker=Task.detached(priority:.utility) {() throws -> (SnapshotDuplicateSignature?,SnapshotReuse?) in
                    let signature=try makeSignature(image,duplicateContext)
                    if !manual,let signature,let previous,signature==previous.signature {
                        return (signature,try SnapshotReuse.read(previous,store:duplicateStore))
                    }
                    return (signature,nil)
                }
                snapshotSignatureWorker=signatureWorker;defer {snapshotSignatureWorker=nil}
                let (signature,reuse)=try await withTaskCancellationHandler {try await signatureWorker.value} onCancel:{signatureWorker.cancel()}
                defer {reuse?.lease.release()}
                guard snapshotCurrent(token:token,manual:manual),snapshots.identityCurrent(context,targetBundleID) else {return}
                if reuse != nil,previous?.visit==visit {_ = snapshotDuplicates.match(frame.display,signature:signature);metrics.unchanged+=1;status="Unchanged · skipped";continue}
                let configuration=settings,policy=settings.privacy,quality=settings.profile.jpegQuality,recognize=snapshots.recognize,localEmbedder=embedder,mediaStore=store,title=frame.title,display=frame.display
                let worker=Task.detached(priority:.utility) {() throws -> PreparedSnapshot in
                    try Task.checkCancellation()
                    if let reuse {
                        var memory=reuse.freshMemory()
                        if configuration.search.provider == .apple {
                            if reuse.source.embeddingModel==localEmbedder.modelID,let vector=reuse.source.embedding,vector.count<=8192,CosineScorer(vector) != nil {memory.embedding=vector;memory.embeddingModel=reuse.source.embeddingModel}
                            else {memory.embedding=localEmbedder.embed(memory.searchableText);memory.embeddingModel=memory.embedding==nil ? nil:localEmbedder.modelID}
                        }
                        try Task.checkCancellation()
                        return .init(memory:memory,data:nil,lease:reuse.lease,imageDigest:reuse.imageDigest,sharedStamp:reuse.imageStamp,indexSource:reuse.source.id)
                    }
                    let regions=try recognize(image);try Task.checkCancellation()
                    let ocr=regions.map(\.text).joined(separator:"\n"),text=policy.sanitize(ocr+(captured.accessibilityText.isEmpty ? "":"\n\n"+captured.accessibilityText))
                    let safeTitle=policy.sanitize(title),safeURL=policy.sanitize(captured.url ?? "")
                    var memory=Memory(app:captured.app,bundleID:captured.bundle,title:safeTitle.text,url:safeURL.text.isEmpty ? nil:safeURL.text,text:text.text,display:display,regions:text.redacted ? []:regions)
                    var data:Data?,lease:MediaAdmissionLease?
                    if policy.retainImages && !text.redacted && !safeTitle.redacted && !safeURL.redacted {
                        // Encoding stays off the main actor. No raw bytes reach
                        // disk until context is checked after recognition.
                        let bytes=NSMutableData()
                        guard let output=CGImageDestinationCreateWithData(bytes,UTType.jpeg.identifier as CFString,1,nil) else {throw OSwindError.unavailable("Cannot encode screenshot")}
                        CGImageDestinationAddImage(output,image,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
                        guard CGImageDestinationFinalize(output),bytes.length<=64*1024*1024 else {throw OSwindError.unavailable("Cannot encode a bounded screenshot")}
                        data=bytes as Data;try Task.checkCancellation();lease=try mediaStore.mediaWriteLease()
                    }
                    if configuration.search.provider == .apple {
                        memory.embedding=localEmbedder.embed(memory.searchableText);memory.embeddingModel=memory.embedding==nil ? nil:localEmbedder.modelID
                    }
                    do {try Task.checkCancellation();return PreparedSnapshot(memory:memory,data:data,lease:lease,imageDigest:data.map {SHA256.hash(data:$0).map {String(format:"%02x",$0)}.joined()})} catch {lease?.release();throw error}
                }
                snapshotWorker=worker;defer {snapshotWorker=nil}
                let prepared=try await withTaskCancellationHandler {try await worker.value} onCancel:{worker.cancel()}
                defer {prepared.lease?.release()}
                guard try await frame.privacyStillMasked() else {metrics.excluded+=1;status="Source privacy changed · snapshot discarded";return}
                guard await snapshotContext(context,token:token,manual:manual,target:targetBundleID,windowID:frame.windowID) != nil else {return}
                var memory=prepared.memory;memory.timestamp=begin
                var imageTree:BackupFileTree?,written:String?,admitted=false
                defer {if !admitted,let written {try? imageTree?.remove(written)}}
                if let data=prepared.data,let lease=prepared.lease {
                    let tree=try BackupFileTree(root:store.root.standardizedFileURL.resolvingSymlinksInPath(),writable:true),identity=try tree.identity()
                    guard identity.device==store.mediaRootIdentity.device,identity.inode==store.mediaRootIdentity.inode else {throw OSwindError.invalid("The library directory changed before screenshot admission")}
                    let relative="images/\(memory.id).jpg";imageTree=tree
                    try lease.withActive(for:store.mediaRootIdentity) {try tree.requireRootIdentity(at:store.root);try tree.write(data,as:relative)}
                    written=relative;memory.imagePath=relative
                }
                if let path=memory.imagePath,let stamp=prepared.sharedStamp,let lease=prepared.lease {
                    let tree=try BackupFileTree(root:store.root.standardizedFileURL.resolvingSymlinksInPath()),identity=try tree.identity()
                    guard identity.device==store.mediaRootIdentity.device,identity.inode==store.mediaRootIdentity.inode else {throw OSwindError.invalid("The library directory changed before screenshot reuse admission")}
                    try lease.withActive(for:store.mediaRootIdentity) {
                        try tree.requireRootIdentity(at:store.root)
                        guard try tree.withFile(path,{_,current in current})==stamp else {throw SnapshotCaptureDeferral(reason:"Prior screenshot changed · next observation starts fresh")}
                    }
                    imageTree=tree
                }
                // The complete AX check preceded the file write. Only a cheap
                // app identity/session check runs here; no actor suspension or
                // cross-process AX call occurs between file and SQL admission.
                guard snapshotCurrent(token:token,manual:manual),snapshots.identityCurrent(context,targetBundleID) else {return}
                try imageTree?.requireRootIdentity(at:store.root);try store.requireMediaRootIdentity();try store.insert(memory);admitted=true
                snapshotDuplicates.remember(frame.display,signature:signature,memory:memory,visit:visit,imageDigest:prepared.imageDigest);metrics.saved+=1
                let saved=memory,passageStore=store
                var pending:String?
                let applePassages=configuration.search.provider == .apple && (settings.search.indexOnLowPower || !ProcessInfo.processInfo.isLowPowerModeEnabled)
                if prepared.indexSource != nil || applePassages {
                    let indexSource=prepared.indexSource
                    let indexing=Task.detached(priority:.utility) {
                        if let indexSource {try passageStore.reuseSnapshotIndexes(from:indexSource,to:saved)}
                        if applePassages {try passageStore.indexApplePassages(saved,embedder:localEmbedder)}
                    }
                    snapshotPassages=indexing;defer {snapshotPassages=nil}
                    do {try await withTaskCancellationHandler {try await indexing.value} onCancel:{indexing.cancel()}}
                    catch {pending=error.localizedDescription}
                }
                guard epoch==token,!Task.isCancelled else {return}
                metrics.lastLatencyMS=Date().timeIntervalSince(begin)*1000
                if let pending {metrics.errors+=1;status="Saved \(captured.app) · search indexing pending: "+pending}
                else {status="Saved \(captured.app) · \(Int(metrics.lastLatencyMS)) ms"}
                // Automatic catch-up sees completed native passages instead of
                // racing the capture worker to build the same long source.
                onCapture?(memory)
            }
            completeVisit=true
        } catch is CancellationError {if epoch==token {status="Snapshot cancelled"}}
        catch let deferral as SnapshotCaptureDeferral {if epoch==token {metrics.excluded+=1;status=deferral.reason}}
        catch {if epoch==token {metrics.errors+=1;status=error.localizedDescription}}
    }
    private func textCurrent(token:UUID,manual:Bool)->Bool {
        !Task.isCancelled && epoch==token && settings.visualCaptureMode == .accessibility && (running || manual) && !suspended && !snapshots.locked() && snapshots.accessibilityPermitted()
    }
    private func captureTextOnce(manual:Bool,targetBundleID:String?) async {
        guard !busy else {return}
        var keptContinuity=false
        defer {if !keptContinuity {lastTextCapture=nil}}
        do {try AccessibilityCaptureRecord.validateScope(settings)}catch {status=error.localizedDescription;return}
        guard manual || targetBundleID==nil else {status="Targeted app capture requires a manual request";return}
        guard !Task.isCancelled,!busy,!suspended,running || manual else {return}
        guard !snapshots.locked() else {status="Locked · text capture suspended";return}
        guard snapshots.accessibilityPermitted() else {status="Accessibility permission required for text-only capture";return}
        let activity=activityAdmission(manual:manual)
        guard activity == .allowed else {
            // A deliberate budget skip is unobserved time, not a failed
            // privacy/context observation. Preserve only the prior digest;
            // the next admitted sample must still validate its full binding.
            keptContinuity=activity == .throttled;return
        }
        busy=true;defer {busy=false};let token=epoch,start=Date(),configuration=settings,sourceStore=store,localEmbedder=embedder,gate=textGate
        lastCapture=start
        do {
            let reserve=Task.detached(priority:.utility) {try AccessibilityCaptureReservation(store:sourceStore,configuration:configuration)}
            textReservationWorker=reserve;defer {textReservationWorker=nil}
            let reservation=try await withTaskCancellationHandler {try await reserve.value} onCancel:{reserve.cancel()}
            defer {reservation.release()}
            guard textCurrent(token:token,manual:manual) else {return}
            let capturedAt=snapshots.now(),observedUptime=snapshots.uptime(),initial=await readSnapshotContext(targetBundleID)
            guard textCurrent(token:token,manual:manual) else {return}
            guard let context=initial,snapshots.identityCurrent(context,targetBundleID) else {status="Application context unavailable or busy";return}
            guard context.bundle != "com.oswind.desktop",context.bundle != Bundle.main.bundleIdentifier else {status="OSwind window · skipped";return}
            guard !context.secure else {metrics.excluded+=1;status="Protected text field · skipped";return}
            if let reason=context.captureExclusion(policy:configuration.privacy) {metrics.excluded+=1;status=reason;return}
            let previous=lastTextCapture,embedding=snapshots.textEmbedding
            let cadence=configuration.profile.effectiveInterval(lowPower:snapshots.lowPower(),thermalLimited:snapshots.thermalLimited(),idleSeconds:manual ? 0:snapshots.idleSeconds(),inactivity:configuration.captureInactivity) ?? 20
            let gapLimit=min(TextObservationSpan.maximumGap,max(10,cadence*2.5))
            let prepare=Task.detached(priority:.utility) {() throws -> PreparedTextObservation in
                var memory=try AccessibilityCaptureRecord.make(context,at:capturedAt,policy:configuration.privacy)
                let digest=try AccessibilityCaptureRecord.digest(memory),binding=try TextObservationCursor.binding(context)
                var continuation:TextObservationCursor?
                if !manual,let previous,previous.canContinue(digest:digest,binding:binding,at:capturedAt,uptime:observedUptime,gapLimit:gapLimit),try sourceStore.accessibilityObservationCanContinue(previous) {continuation=previous}
                if continuation==nil {
                    if !manual {memory.textObservation=TextObservationSpan()}
                    try memory.textObservation?.validated(for:memory)
                    if configuration.search.provider == .apple {
                        memory.embedding=try embedding(memory.searchableText,localEmbedder);memory.embeddingModel=memory.embedding==nil ? nil:localEmbedder.modelID
                    }
                }
                try Task.checkCancellation();return PreparedTextObservation(memory:memory,digest:digest,binding:binding,continuation:continuation)
            }
            textPreparationWorker=prepare;defer {textPreparationWorker=nil}
            let prepared=try await withTaskCancellationHandler {try await prepare.value} onCancel:{prepare.cancel()}
            guard textCurrent(token:token,manual:manual) else {return}
            let latest=await readSnapshotContext(targetBundleID)
            guard textCurrent(token:token,manual:manual) else {return}
            guard let latest,SnapshotContextBinding.matches(context,latest),snapshots.identityCurrent(latest,targetBundleID),
                  latest.captureExclusion(policy:configuration.privacy)==nil else {metrics.excluded+=1;status="Context changed · text discarded";return}
            let proposed=prepared.memory,commitPermitted=snapshots.textCommitPermitted
            let commit=Task.detached(priority:.utility) {
                let admitted:Memory=try gate.commit {
                    try Task.checkCancellation()
                    guard commitPermitted() else {throw CancellationError()}
                    if let cursor=prepared.continuation {return try sourceStore.extendAccessibilityObservation(cursor,at:capturedAt,reservation:reservation)}
                    try sourceStore.insertAccessibilityCapture(proposed,reservation:reservation);return proposed
                }
                _ = sourceStore.finishRecapInvalidation()
                return admitted
            }
            textCommitWorker=commit;defer {textCommitWorker=nil}
            let memory=try await withTaskCancellationHandler {try await commit.value} onCancel:{commit.cancel()}
            if prepared.continuation==nil {metrics.saved+=1}else {metrics.unchanged+=1;metrics.coalesced+=1}
            guard textCurrent(token:token,manual:manual) else {return}
            if !manual,let span=memory.textObservation {
                lastTextCapture=TextObservationCursor(id:memory.id,digest:prepared.digest,binding:prepared.binding,first:memory.timestamp,last:capturedAt,uptime:observedUptime,span:span);keptContinuity=true
            }
            if prepared.continuation != nil {metrics.lastLatencyMS=Date().timeIntervalSince(start)*1000;status="Observed unchanged text · \(memory.textObservation?.samples ?? 1) samples";onObservation?(memory);return}
            var pending:String?
            if configuration.search.provider == .apple && (settings.search.indexOnLowPower || !ProcessInfo.processInfo.isLowPowerModeEnabled) {
                let indexing=Task.detached(priority:.utility) {try sourceStore.indexApplePassages(memory,embedder:localEmbedder)}
                snapshotPassages=indexing;defer {snapshotPassages=nil}
                do {try await withTaskCancellationHandler {try await indexing.value} onCancel:{indexing.cancel()}}catch {pending=error.localizedDescription}
            }
            guard textCurrent(token:token,manual:manual) else {return}
            metrics.lastLatencyMS=Date().timeIntervalSince(start)*1000
            if let pending {metrics.errors+=1;status="Saved accessible text · search indexing pending: "+pending}
            else {status="Saved accessible text · "+memory.app}
            onCapture?(memory)
        } catch is CancellationError {if epoch==token {status="Text capture cancelled"}}
        catch let refusal as SnapshotCaptureDeferral {if epoch==token {status=refusal.reason}}
        catch {if epoch==token {metrics.errors+=1;status=error.localizedDescription}}
    }
    nonisolated public static func fingerprint(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 32 * 18)
        pixels.withUnsafeMutableBytes { bytes in if let ctx = CGContext(data: bytes.baseAddress, width: 32, height: 18, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) { ctx.interpolationQuality = .low; ctx.draw(image, in: CGRect(x: 0,y: 0,width: 32,height: 18)) } }; return pixels
    }
    nonisolated public static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double { guard a.count == b.count, !a.isEmpty else { return .infinity }; return Double(zip(a,b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count) }
}
