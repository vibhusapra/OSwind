#if DEBUG
import AppKit
import SwiftUI
import OSwindCore

/// Renders only the app's own sample workspace for artifact QA; never reads the desktop.
@MainActor enum PreviewExporter {
    static func export(model: AppModel, path: String) async throws {
        var size = NSSize(width:1320,height:850)
        if let index = CommandLine.arguments.firstIndex(of:"--preview-size"), index+1 < CommandLine.arguments.count {
            let dimensions = CommandLine.arguments[index+1].split(separator:"x").compactMap { Double($0) }
            if dimensions.count == 2 { size = NSSize(width:max(1000,min(3000,dimensions[0])),height:max(680,min(2000,dimensions[1]))) }
        }
        let content: AnyView
        if ["UnavailableScopeHistory","UnavailableScopeCompact"].contains(model.section) {
            let compact=model.section=="UnavailableScopeCompact"
            let entity=try model.store.createEntity(kind:.project,name:"Launch review · authored sample"),chat=try model.store.createChat(title:"Launch decision · authored sample")
            _=try model.store.appendChatTurn(sessionID:chat.id,question:"What did we decide about the launch?",answer:.init(text:"Keep the rollout small and finish the device check before expanding it.\n\nThis is an authored saved answer. Its original project was removed; the answer retains its recorded restriction.",sources:[],provider:"Evidence only · authored sample",duration:0),filter:.init(app:"Notes",entityID:entity.id))
            try model.store.deleteEntity(entity.id);model.section="Ask";model.selectChat(chat.id)
            guard model.chatTurns.count==1,model.chatTurns[0].filter.unavailableEntityScope != nil else {throw OSwindError.unavailable("Authored unavailable history did not load")}
            size=compact ? NSSize(width:1000,height:700):NSSize(width:1320,height:900);content=AnyView(WorkspaceView().environmentObject(model))
        } else if ["WorkflowEditing","WorkflowEmpty","WorkflowCompact"].contains(model.section) {
            let workflow=try await WorkflowPreview.make(store:model.store,empty:model.section=="WorkflowEmpty")
            size=model.section=="WorkflowCompact" ? NSSize(width:860,height:760):NSSize(width:1120,height:900)
            content=AnyView(WorkflowView(model:workflow,openMemories:{}))
        } else if ["VoiceReady","VoiceListening","VoiceTranscribing","VoiceReview"].contains(model.section) {
            let voice=VoiceTypingModel.preview(store:model.store,draft:model.drafting,stage:model.section)
            size=NSSize(width:760,height:740);content=AnyView(ContextualDraftView(draft:model.drafting,privacy:model.settings.privacy,voice:voice))
        } else if ["ClipboardOff","ClipboardReady","ClipboardPermission","ClipboardPaused"].contains(model.section) {
            let sample=try await ClipboardSettingsPreview.make(store:model.store,stage:model.section)
            size=NSSize(width:940,height:660)
            content=AnyView(VStack(alignment:.leading,spacing:12) {Text("Copied text · sample").font(.title2.weight(.medium));Form {ClipboardContextSettingsView(model:sample.model,enabled:.constant(sample.enabled))}.formStyle(.grouped);Spacer()}.padding(24))
        } else if ["ToolsReady","ToolsCompact","ToolsResult","ToolsReview","ToolsEmpty","ToolsSetup"].contains(model.section) {
            let stage=model.section,tools=try await MCPToolsPreview.make(store:model.store,stage:stage)
            if stage=="ToolsReview",let review=tools.pendingReview {size=NSSize(width:680,height:720);content=AnyView(MCPActionReviewView(review:review,cancel:{},confirm:{}))}
            else if stage=="ToolsSetup" {size=NSSize(width:700,height:680);content=AnyView(MCPConnectionsView(model:tools))}
            else {size=stage=="ToolsCompact" ? NSSize(width:770,height:570):NSSize(width:1100,height:780);content=AnyView(MCPToolsView(model:tools).environmentObject(model))}
        } else if model.section == "ContextualDraft" {
            let answer=Answer(text:"Yesterday, we finished the release checklist and agreed to keep the rollout small [1].\n\nToday, I’m checking the remaining regressions. Maya owns the release decision; the deadline is Friday [2].\n\nBlocker: the final device check is still open.",sources:[.init(memory:Memory(id:"draft-sample-1",app:"Notes",title:"Release checklist · sample",text:"We finished the release checklist and agreed to keep the rollout small."),score:1,match:"sample"),.init(memory:Memory(id:"draft-sample-2",app:"Notes",title:"Release owner · sample",text:"Maya owns the release decision. The deadline is Friday. The final device check is still open."),score:1,match:"sample")],provider:"Local model · sample",duration:0)
            model.drafting.review(answer,validate:{})
            size=NSSize(width:760,height:740);content=AnyView(ContextualDraftView(draft:model.drafting,privacy:model.settings.privacy,voice:model.voice))
        } else if model.section == "ActivityCalendar" {
            let zone=TimeZone(identifier:"America/New_York")!;var calendar=Calendar(identifier:.gregorian);calendar.timeZone=zone
            for day in 1...30 where day%7 != 0 {
                for ordinal in 0..<(day%6+1)*3 {
                    let timestamp=calendar.date(from:DateComponents(year:2024,month:11,day:day,hour:9+ordinal%9,minute:ordinal%3*15))!
                    try model.store.insert(Memory(id:"calendar-render-\(day)-\(ordinal)",timestamp:timestamp,kind:ordinal%4==0 ? .audio:.screen,app:["Safari","Notes","Terminal"][ordinal%3],title:"Owned calendar sample",text:"Invented activity for layout review",favorite:ordinal%5==0,tags:["sample"]))
                }
            }
            for (index,stamp) in ["2024-11-03T01:30:00-04:00","2024-11-03T01:30:00-05:00"].enumerated() {try model.store.insert(Memory(id:"calendar-render-repeated-\(index)",timestamp:try QueryScopeResolver.instant(stamp),app:"Notes",title:"Repeated clock hour · sample",text:"Invented repeated-hour sample"))}
            model.section="Calendar";model.activity.updateTimeZone(zone);model.activity.month="2024-11";model.activity.selectedDay="2024-11-03";model.refresh(forceStatistics:true);model.activity.activate()
            let deadline=ContinuousClock.now.advanced(by:.seconds(15))
            while (model.activity.busy || model.activity.snapshot?.selectedDay != "2024-11-03"),ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(20))}
            guard let snapshot=model.activity.snapshot,!model.activity.busy,snapshot.totalSources>0,snapshot.hours.count==25 else {throw OSwindError.unavailable("Calendar sample did not finish with complete counts")}
            content=AnyView(WorkspaceView().environmentObject(model))
        } else if ["MeetingsUpcoming","MeetingsCompact","MeetingsQuiet","MeetingsSetup"].contains(model.section) {
            let requested=model.section,date=Date()
            let calendar=try MeetingCalendar(id:"owned-meeting-preview",title:"Work · sample",account:"Authored local calendar")
            let events=[try MeetingOccurrence(calendarID:calendar.id,seriesID:"owned-review",start:date.addingTimeInterval(180),end:date.addingTimeInterval(1980),title:"Orion release review · sample",participants:["Mira Chen","Alex Rivera"],joinURL:URL(string:"https://meet.example/owned-sample"),timeZone:"America/Los_Angeles"),try MeetingOccurrence(calendarID:calendar.id,seriesID:"owned-research",start:date.addingTimeInterval(7200),end:date.addingTimeInterval(10800),title:"Retrieval benchmark working session · sample",timeZone:"Europe/London")]
            var settings=AppSettings();settings.meetings.enabled=true;settings.meetings.calendarIDs=[calendar.id];settings.meetings.boundLibrary=try model.store.authorizeMeetingLibrary();settings.meetings.reminders=true;settings.meetings.includeParticipants=true
            let provider=MeetingCalendarProvider(access:{.full},request:{.full},calendars:{[calendar]},events:{_,_,_,_ in .init(events:events,revision:0)},revision:{0})
            let delivery=MeetingNotificationDelivery(allowed:{false},request:{false},post:{_ in throw OSwindError.invalid("Preview cannot post notifications")},remove:{_ in},clear:{_ in})
            let meetings=MeetingsModel(store:model.store,settings:requested=="MeetingsQuiet" ? AppSettings():settings,provider:provider,delivery:delivery,now:{date},locked:{false},automaticPolling:false)
            if requested != "MeetingsQuiet" {meetings.start();let deadline=ContinuousClock.now.advanced(by:.seconds(10));while meetings.busy,ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(10))};guard meetings.events.count==2 else {throw OSwindError.unavailable("Authored meeting preview did not load")}}
            if requested=="MeetingsSetup" {meetings.connect();let deadline=ContinuousClock.now.advanced(by:.seconds(10));while meetings.busy,ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(10))};size=NSSize(width:820,height:900);content=AnyView(Form {MeetingSettingsSections(model:meetings)}.formStyle(.grouped).padding())}
            else {size=requested=="MeetingsCompact" ? NSSize(width:770,height:570):NSSize(width:1100,height:780);content=AnyView(MeetingsView(model:meetings).environmentObject(model))}
        } else if model.section == "VisualSearch" {
            model.section="Memories";model.mode = .visual;model.refresh()
            let deadline=ContinuousClock.now.advanced(by:.seconds(30))
            while model.refreshing,ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(20))}
            guard !model.refreshing,model.hits.contains(where:{$0.visual != nil}) else {throw OSwindError.unavailable("Visual sample search did not finish with source-validated matches")}
            content=AnyView(WorkspaceView().environmentObject(model))
        } else if model.section == "VaultLocked" || model.section == "VaultClosing" {
            let session=try await AppSession.previewVault(in:model.store.root,state:model.section == "VaultClosing" ? .closing:.locked)
            size=NSSize(width:1000,height:850);content=AnyView(VaultLockedView(session:session))
        } else if model.section == "VaultSetup" {
            let session=AppSession(selection:.init(url:model.store.root,requiresExisting:true,origin:"preview"),locked:{false})
            size=NSSize(width:600,height:620);content=AnyView(VaultSetupView(session:session))
        } else if model.section == "LibraryWipeResult" || model.section == "LibraryWipePending" {
            let pending=model.section=="LibraryWipePending"
            if pending {let target=model.store.root.appendingPathComponent("owned-keep");try Data([1]).write(to:target);try FileManager.default.createSymbolicLink(at:model.store.root.appendingPathComponent("images/owned-pending"),withDestinationURL:target)}
            model.wipeLocalLibrary();while model.libraryWipe.busy {try await Task.sleep(nanoseconds:10_000_000)}
            size=NSSize(width:760,height:520);content=AnyView(VStack(alignment:.leading,spacing:18) {Text("Your local library.").font(.title2);LibraryWipeStatusView(model:model.libraryWipe,retry:{});Text("Capture, audio, API access and scheduling stay off. Resume when you are ready.").foregroundStyle(.secondary);Spacer()}.padding(28))
        } else if model.section == "TextObservationHealth" {
            var metrics=CaptureMetrics();metrics.saved=12;metrics.coalesced=180;metrics.unchanged=184;metrics.excluded=7
            size=NSSize(width:600,height:360);content=AnyView(VStack(alignment:.leading,spacing:18) {Text("Capture health · sample").font(.title2);CaptureHealthSummary(metrics:metrics);Text("Joined samples extend an existing text source. Duplicate frames are skipped.").font(.caption).foregroundStyle(.secondary);Spacer()}.padding(28))
        } else if model.section == "TextObservationDetail" || model.section == "TextObservationCards" {
            let first=Date(timeIntervalSince1970:1730611800)
            var source=Memory(id:"owned-observation-preview",timestamp:first,endTimestamp:first.addingTimeInterval(45),app:"Notes · sample",bundleID:"org.oswind.owned-preview",title:"Release review · sample",text:"Maya owns the release checklist. The deadline is Friday. This is authored sample text for layout review.",display:"accessibility-window")
            source.textObservation=TextObservationSpan(sessionID:"A4C884AF-88F7-4EA8-8D4A-5C8A34858C2A",samples:10,largestGapSeconds:5);try model.store.insert(source)
            if model.section=="TextObservationDetail" {
                model.selected=source;let deadline=ContinuousClock.now.advanced(by:.seconds(10))
                while model.selectedPIIScan==nil,model.selectedPIIScanError==nil,ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(10))}
                guard model.selectedPIIScan?.state == .notRecorded else {throw OSwindError.unavailable("Owned observation preview did not load its source check status")}
                size=NSSize(width:850,height:760);content=AnyView(MemoryDetail(memory:source,query:"").environmentObject(model))
            }
            else {size=NSSize(width:760,height:580);content=AnyView(VStack(alignment:.leading,spacing:20) {Text("Sampled desktop text").font(.title2);MemoryCard(hit:SearchHit(memory:source,score:1,match:"owned sample")).frame(width:310);Spacer()}.padding(28).environmentObject(model))}
        } else if model.section == "LinkedRecapDetail" {
            let source=Memory(id:"recap-preview-source",app:"Notes",title:"Release decision · sample",text:"Maya owns the release. The deadline is Friday.")
            try model.store.insert(source)
            let recap=try model.store.saveRecap(Answer(text:"Maya owns the release, due Friday [1].",sources:[SearchHit(memory:source,score:1,match:"fixture")],provider:"evidence",duration:0),title:"Release recap · sample")
            size=NSSize(width:850,height:760);content=AnyView(MemoryDetail(memory:recap,query:"").environmentObject(model))
        } else if model.section == "CleanupResult" {
            try model.store.insert(Memory(id:"synthetic-retention-preview",timestamp:Date(timeIntervalSince1970:100),text:"Owned old source for cleanup rendering"))
            model.maintain()
            while model.maintenanceBusy {try await Task.sleep(nanoseconds:10_000_000)}
            size=NSSize(width:760,height:720);content=AnyView(SettingsView(initialTab:"Data").environmentObject(model))
        } else if model.section == "DeletionResult",let candidate=model.hits.first?.memory {
            model.delete(candidate)
            while model.deletingID != nil {try await Task.sleep(nanoseconds:10_000_000)}
            model.section="Memories";content=AnyView(WorkspaceView().environmentObject(model))
        } else if model.section == "HistoryErasure" {
            size=NSSize(width:720,height:760);content=AnyView(HistoryErasureView().environmentObject(model))
        } else if model.section == "RoutineEditor" {
            var sample=RoutineDefinition();sample.ai=model.settings.ai
            size=NSSize(width:760,height:850);content=AnyView(RoutineEditor(value:sample,revision:nil,model:model.routines).environmentObject(model))
        } else if model.section == "RoutinesQuiet" {
            model.settings.routinesEnabled=true
            size=NSSize(width:900,height:700);content=AnyView(RoutinesView(model:model.routines).environmentObject(model))
        } else if model.section == "OnboardingPreview" {
            size=NSSize(width:590,height:720);content=AnyView(OnboardingView().environmentObject(model))
        } else if model.section == "SettingsConnectQuiet" {
            model.settings.apiEnabled=true
            size=NSSize(width:760,height:720);content=AnyView(SettingsView(initialTab:"Connect").environmentObject(model))
        } else if model.section == "Routines" {
            if model.routines.items.isEmpty {
                var sample=RoutineDefinition();sample.title="Evening reflection · sample";sample.window = .last24Hours
                _ = model.routines.save(sample,revision:nil)
                _ = try await RoutineRunner(store:model.store,embedder:model.embedder).runNow(sample.id,settings:model.settings)
                model.routines.reload()
            }
            content=AnyView(WorkspaceView().environmentObject(model))
        } else if model.section == "NativeModelDownloads" || model.section == "NativeModelDownloadBusy" {
            if model.section == "NativeModelDownloadBusy" {model.nativeModels.start(.parakeet){_ in}}
            size=NSSize(width:760,height:650)
            content=AnyView(VStack(alignment:.leading,spacing:24) {
                Text("Set up local speech.").font(.title2.weight(.medium))
                Text("Download the models you want to use. Current audio work and model choices stay under your control.").foregroundStyle(.secondary)
                NativeModelDownloadView(setup:model.nativeModels,kind:.parakeet)
                Divider()
                NativeModelDownloadView(setup:model.nativeModels,kind:.speakers)
            }.padding(28).environmentObject(model))
        } else if model.section == "SettingsSpeakerAudio" {
            model.settings.speech.engine = .parakeet; model.settings.diarization.enabled=true
            model.settings.diarization.modelDirectory="/path/to/local/community1-model"
            size = NSSize(width:760,height:900); content = AnyView(SettingsView(initialTab:"Audio").environmentObject(model))
        } else if model.section == "SettingsNativeAudio" {
            model.settings.speech.engine = .parakeet
            size = NSSize(width:760,height:800); content = AnyView(SettingsView(initialTab:"Audio").environmentObject(model))
        } else if model.section == "SettingsAudio" {
            size = NSSize(width:760,height:720); content = AnyView(SettingsView(initialTab:"Audio").environmentObject(model))
        } else if model.section == "SnapshotRegions" || model.section == "SnapshotDisplayRegions" {
            let displayMode=model.section=="SnapshotDisplayRegions"
            let first="11111111-1111-4111-8111-111111111111",second="22222222-2222-4222-8222-222222222222"
            model.settings.snapshotRegions.focusedWindowCrop=SnapshotRegion(x:0.1,y:0.15,width:0.7,height:0.65)
            if displayMode {model.settings.snapshotRegions.selectedDisplays=[first];model.settings.snapshotRegions.displayCrops[first]=SnapshotRegion(x:0.1,y:0.15,width:0.7,height:0.65)}
            size=NSSize(width:760,height:displayMode ? 640:470)
            content=AnyView(VStack(alignment:.leading,spacing:20) {
                Text(displayMode ? "Choose your displays.":"Remember just this region.").font(.title2.weight(.medium))
                SnapshotRegionsView(configuration:Binding(get:{model.settings.snapshotRegions},set:{model.settings.snapshotRegions=$0}),displayMode:displayMode,replay:true,displays:[.init(id:first,name:"Built-in display · sample",size:CGSize(width:1512,height:982)),.init(id:second,name:"Studio display · sample",size:CGSize(width:2560,height:1440))])
                Spacer(minLength:0)
            }.padding(28))
        } else if model.section == "SettingsCapture" || model.section == "SettingsPrivacy" {
            size=NSSize(width:760,height:720);content=AnyView(SettingsView(initialTab:model.section == "SettingsCapture" ? "Capture":"Privacy").environmentObject(model))
        } else if model.section == "SettingsData" || model.section == "SettingsDataQuiet" {
            size = NSSize(width:760,height:720); content = AnyView(SettingsView(initialTab:"Data").environmentObject(model))
        } else if model.section == "LibraryOpening" {
            size=NSSize(width:1000,height:680);content=AnyView(LibraryRecoveryView(session:AppSession.previewOpening(in:model.store.root),locationLabel:"Sample library · stored on this Mac"))
        } else if model.section == "LibraryRecovery" {
            size = NSSize(width:1000,height:760); content = AnyView(LibraryRecoveryView(session:AppSession(selection:LibraryLocationSelection(url:model.store.root.appendingPathComponent("disconnected-drive"),requiresExisting:true,origin:"preview")),locationLabel:"External volume / sample OSwind library"))
        } else if ["SettingsVisualMemory","VisualPreparationBusy","VisualPreparationError"].contains(model.section) {
            if model.section != "SettingsVisualMemory" {
                model.visualModelSetup.start {_ in}
                try await Task.sleep(for:.milliseconds(150))
            }
            size=NSSize(width:800,height:1040)
            content=AnyView(Form {VisualModelSettingsView()}.formStyle(.grouped).padding(12).environmentObject(model))
        } else if model.section == "SettingsModels" {
            size = NSSize(width:760,height:720); content = AnyView(SettingsView(initialTab:"Models").environmentObject(model))
        } else if ["QueryOCRMatches","QueryOCRAll","QueryOCRNoMatch"].contains(model.section) {
            let memory = try OCRHighlightsPreview.memory(in:model)
            size = NSSize(width:850,height:760)
            content = AnyView(MemoryDetail(memory:memory,query:model.section == "QueryOCRNoMatch" ? "nebula":"budget",initialHighlightAll:model.section == "QueryOCRAll").environmentObject(model))
        } else if model.section == "MemoryDetail", let candidate = model.hits.first?.memory,let memory=try? model.store.hydrate(candidate) {
            size = NSSize(width:850,height:760); content = AnyView(MemoryDetail(memory:memory,query:model.query).environmentObject(model))
        } else { content = AnyView(WorkspaceView().environmentObject(model)) }
        let view = NSHostingView(rootView:content.frame(width:size.width,height:size.height).background(Color(nsColor:.windowBackgroundColor)).preferredColorScheme(NSApp.appearance?.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? .dark : .light))
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = view
        view.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        // Allow the app's own async excerpt views to finish before rasterizing.
        try await Task.sleep(nanoseconds:350_000_000)
        view.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw NSError(domain:"OSwindPreview",code:1) }
        view.cacheDisplay(in:view.bounds,to:rep)
        guard let png = rep.representation(using:.png,properties:[:]) else { throw NSError(domain:"OSwindPreview",code:2) }
        try png.write(to:URL(fileURLWithPath:path)); window.close()
    }
}
#endif
