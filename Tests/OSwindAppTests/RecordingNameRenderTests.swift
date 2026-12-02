import XCTest
import AppKit
import SwiftUI
@testable import OSwindCore
@testable import OSwind

/// Authored native component rasters, never a general desktop screenshot.
@MainActor final class RecordingNameRenderTests:XCTestCase {
    private var root:URL!,app:AppModel!,extra=[RecordedMeetingsModel]()
    override func setUpWithError()throws {
        root=FileManager.default.temporaryDirectory.appendingPathComponent("owned-recording-name-render-"+UUID().uuidString)
        app=try AppModel(root:root.appendingPathComponent("library"),startServices:false,recordingsLocked:{false})
        app.showOnboarding=false
    }
    override func tearDown()async throws {
        extra.forEach {$0.deactivate()};app.prepareForLibrarySwitch();await app.cancelExternalWorkAndWait()
        try app.store.close();app=nil;try FileManager.default.removeItem(at:root)
    }
    private func settle(_ archive:RecordedMeetingsModel)async throws {
        let end=SuspendingClock.now.advanced(by:.seconds(15))
        // A quiet model can precede the hosted view's appearance. These
        // fixtures require the selected name read to complete before QA.
        while archive.busy || archive.names.loading || archive.names.saving || !archive.names.loaded,SuspendingClock.now<end {try await Task.sleep(for:.milliseconds(5))}
        XCTAssertFalse(archive.busy);XCTAssertFalse(archive.names.loading);XCTAssertFalse(archive.names.saving)
    }
    @MainActor private final class HostedAppearance {var mounted=false}
    private struct HostedContent<Content:View>:View {
        let content:Content,delay:Duration?,appeared:()->Void
        @State private var mounted=false
        var body:some View {
            Group {
                if delay==nil || mounted {content.onAppear(perform:appeared)}else {Color.clear}
            }.task {
                guard let delay else {return}
                do {try await Task.sleep(for:delay);mounted=true}catch {}
            }
        }
    }
    private enum RenderWaitError:Error {case appearanceTimedOut}
    private func render<Content:View>(_ content:Content,size:NSSize,dark:Bool,to path:URL,appearanceDelay:Duration?=nil,ready:()async throws->Void)async throws {
        let appearance=HostedAppearance()
        let hosted=HostedContent(content:content,delay:appearanceDelay,appeared:{appearance.mounted=true})
        let view=NSHostingView(rootView:hosted.frame(width:size.width,height:size.height).background(Color(nsColor:.windowBackgroundColor)).preferredColorScheme(dark ? .dark:.light))
        let window=NSWindow(contentRect:.init(origin:.zero,size:size),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=view
        defer {window.contentView=nil;window.close()}
        view.layoutSubtreeIfNeeded();window.displayIfNeeded()
        // The model may already be loaded by another owner. Wait for this
        // particular hosted content to appear before reading its readiness.
        let end=SuspendingClock.now.advanced(by:.seconds(15))
        while !appearance.mounted,SuspendingClock.now<end {try await Task.sleep(for:.milliseconds(5))}
        guard appearance.mounted else {XCTFail("Hosted content did not appear before render readiness");throw RenderWaitError.appearanceTimedOut}
        try await ready()
        try await Task.sleep(for:.milliseconds(250));view.layoutSubtreeIfNeeded();window.displayIfNeeded()
        let bitmap=try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:view.bounds))
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let bytes=try XCTUnwrap(bitmap.representation(using:.png,properties:[:]));try bytes.write(to:path,options:.withoutOverwriting)
        XCTAssertGreaterThan(bytes.count,4000)
    }
    func testReadinessWaitsForScheduledAppearanceAndSelectedNameLoad()async throws {
        var original=Memory(id:"owned-deferred-appearance",kind:.audio,app:"Owned meeting",title:"Authored readiness fixture",text:"Authored fixture; no recorded audio.")
        original.audioSessionID="owned-deferred-session";try app.store.insert(original)
        let source=try XCTUnwrap(app.store.recordedMeetingPage().sources.first)
        _=try app.store.saveRecordedMeetingName("Deferred appearance name",for:source)
        let archive=app.recordedMeetings
        XCTAssertFalse(archive.busy);XCTAssertFalse(archive.names.loading);XCTAssertFalse(archive.names.loaded)
        let appearance=Task {@MainActor in try await Task.sleep(for:.milliseconds(50));archive.activate()}
        do {
            try await settle(archive)
            XCTAssertTrue(archive.names.loaded,"A quiet model before scheduled appearance is not a completed selected-name load")
            XCTAssertEqual(archive.names.rows.count,1)
            _=try await appearance.value
        }catch {appearance.cancel();_ = await appearance.result;throw error}
        archive.deactivate()
        XCTAssertEqual(try app.store.get(original.id)?.text,original.text)
    }
    func testRenderWaitsForActualHostedAppearanceBeforeReadiness()async throws {
        guard let path=ProcessInfo.processInfo.environment["OSWIND_RECORDING_NAMES_UI_QA_DIR"] else {throw XCTSkip("Explicit owned recording-name component output required")}
        let output=URL(fileURLWithPath:path).appendingPathComponent("appearance-control");try Paths.ensure(output)
        var original=Memory(id:"owned-hosted-appearance",kind:.audio,app:"Owned meeting",title:"Authored hosted lifecycle",text:"Authored fixture; no audio or desktop capture.")
        original.audioSessionID="owned-hosted-session";try app.store.insert(original)
        let source=try XCTUnwrap(app.store.recordedMeetingPage().sources.first)
        _=try app.store.saveRecordedMeetingName("Hosted lifecycle name",for:source)
        let archive=app.recordedMeetings
        archive.activate();try await settle(archive)
        XCTAssertTrue(archive.names.loaded)
        var actualAppearance=false
        let content=RecordedMeetingsView(model:archive).environmentObject(app).onAppear {actualAppearance=true}
        try await render(content,size:.init(width:1120,height:800),dark:false,to:output.appendingPathComponent("deferred-host.png"),appearanceDelay:.milliseconds(50)) {
            XCTAssertTrue(actualAppearance,"A preloaded model is not this hosted view's appearance")
            try await self.settle(archive)
            XCTAssertTrue(archive.names.loaded);XCTAssertEqual(archive.names.rows.count,1)
        }
        archive.deactivate()
        XCTAssertEqual(try app.store.get(original.id),original)
    }
    func testRenderNamesConflictsEditorsAndDraftRecoveryInBothAppearances()async throws {
        guard let path=ProcessInfo.processInfo.environment["OSWIND_RECORDING_NAMES_UI_QA_DIR"] else {throw XCTSkip("Explicit owned recording-name component output required")}
        let output=URL(fileURLWithPath:path);try Paths.ensure(output)
        var original=Memory(id:"authored-recording",timestamp:Date(timeIntervalSince1970:1_793_700_000),endTimestamp:Date(timeIntervalSince1970:1_793_701_800),kind:.audio,app:"Owned meeting",bundleID:"owned.meeting",title:"Original studio capture",text:"Authored UI fixture. No microphone, system audio or ASR was used.")
        original.audioSessionID="owned-render-session";try app.store.insert(original)
        let source=try XCTUnwrap(app.store.recordedMeetingPage().sources.first)
        let saved=try app.store.saveRecordedMeetingName("Planning review and launch checklist",for:source)
        let archive=app.recordedMeetings
        func workspace(_ state:String,_ expected:Int)async throws {
            for dark in [false,true] {for (suffix,size) in [("regular",NSSize(width:1120,height:800)),("compact",NSSize(width:900,height:660))] {
                try await render(RecordedMeetingsView(model:archive).environmentObject(app),size:size,dark:dark,to:output.appendingPathComponent(state+"-"+suffix+(dark ? "-dark.png":"-light.png"))) {
                    try await self.settle(archive);XCTAssertEqual(archive.names.rows.count,expected);XCTAssertTrue(archive.names.loaded)
                    let session=try XCTUnwrap(archive.sessions.first)
                    XCTAssertEqual(archive.nameSummaries[session.id]?.hasConflicts,expected>1)
                    XCTAssertEqual(archive.title(for:session),expected==1 ? "Planning review and launch checklist":"Original studio capture")
                }
                archive.deactivate()
            }}
        }
        try await workspace("named",1)
        var extraNames=[String]()
        for index in 1...8 {
            var value=try XCTUnwrap(app.store.get(saved.id));value.id="authored-name-conflict-\(index)";value.title="Alternative planning title \(index): roadmap, launch and follow-up"
            try app.store.insert(value);extraNames.append(value.id)
        }
        try await workspace("conflicts",9)
        for id in extraNames {let snapshot=try XCTUnwrap(app.store.recordedMeetingDetails(for:source).first {$0.id==id});_=try app.store.removeRecordedMeetingName(snapshot,for:source)}
        archive.activate();try await settle(archive);archive.names.beginEditing()
        archive.names.draft="Our next planning review"
        let reviewed=try XCTUnwrap(archive.names.editor)
        for dark in [false,true] {
            try await render(RecordingNameEditorView(names:archive.names,archive:archive,review:reviewed),size:.init(width:500,height:430),dark:dark,to:output.appendingPathComponent(dark ? "editor-dark.png":"editor-light.png")) {XCTAssertTrue(archive.names.canSave)}
        }
        _=try app.store.saveRecordedMeetingName("A newer name from another window",for:source,replacing:try XCTUnwrap(reviewed.expected))
        archive.names.saveEditor();try await settle(archive)
        XCTAssertNotNil(archive.names.editorError);XCTAssertEqual(archive.names.draft,"Our next planning review");XCTAssertFalse(archive.names.canSave)
        for dark in [false,true] {
            try await render(RecordingNameEditorView(names:archive.names,archive:archive,review:reviewed),size:.init(width:500,height:540),dark:dark,to:output.appendingPathComponent(dark ? "stale-draft-dark.png":"stale-draft-light.png")) {XCTAssertNotNil(archive.names.editorError)}
        }
        archive.names.reviewLatest();archive.names.editorDismissed();try await settle(archive)
        XCTAssertEqual(archive.names.draft,"Our next planning review");XCTAssertEqual(archive.names.editor?.expected?.name,"A newer name from another window")
        archive.deactivate()
        let gate=ImportWorkerGate();defer {gate.release()}
        let names=RecordingNamesModel(store:app.store,work:app.libraryWork,save:{store,name,source,expected in try gate.pause();return try store.saveRecordedMeetingName(name,for:source,replacing:expected)})
        let savingArchive=RecordedMeetingsModel(store:app.store,work:app.libraryWork,nameDetails:names);savingArchive.allowed={true};extra.append(savingArchive)
        savingArchive.activate();try await settle(savingArchive);names.beginEditing();names.draft="Draft held while saving"
        let savingReview=try XCTUnwrap(names.editor);names.saveEditor();await fulfillment(of:[gate.entered],timeout:5)
        for dark in [false,true] {
            try await render(RecordingNameEditorView(names:names,archive:savingArchive,review:savingReview),size:.init(width:500,height:430),dark:dark,to:output.appendingPathComponent(dark ? "saving-dark.png":"saving-light.png")) {XCTAssertTrue(names.saving);XCTAssertFalse(names.canSave)}
        }
        gate.release();try await settle(savingArchive)
        XCTAssertEqual(try app.store.get(original.id),original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at:output,includingPropertiesForKeys:nil).filter {$0.pathExtension=="png"}.count,14)
    }
}
