import XCTest
import CSQLite
@testable import OSwindCore

/// Actual two-library service, signed/encrypted folder and authored PCM bytes.
/// Fake credential storage/machine binding; no physical Mac/provider/ASR claim.
extension SyncNativeReceivedRetirementTests {
    private func sessionWave()->Data {
        var value=Data()
        func append<T:FixedWidthInteger>(_ number:T) {var little=number.littleEndian;withUnsafeBytes(of:&little) {value.append(contentsOf:$0)}}
        value.append(Data("RIFF".utf8));append(UInt32(36+3200));value.append(Data("WAVEfmt ".utf8));append(UInt32(16));append(UInt16(1));append(UInt16(1));append(UInt32(16000));append(UInt32(32000));append(UInt16(2));append(UInt16(16));value.append(Data("data".utf8));append(UInt32(3200))
        for sample in 0..<1600 {append(Int16(sample%32<16 ? 2000:-2000))};return value
    }
    private func sessionClip(_ id:String,_ offset:Double,store:MemoryStore,session:String="authored-session-alpha")throws->Memory {
        let date=Date(timeIntervalSince1970:1700000000+offset),path="audio/"+id+".wav"
        try sessionWave().write(to:store.root.appendingPathComponent(path),options:.withoutOverwriting)
        var value=Memory(id:id,timestamp:date,endTimestamp:date.addingTimeInterval(0.1),kind:.audio,app:"Authored session fixture",title:"Authored capture",text:"Authored speech "+id)
        value.audioSessionID=session;value.audioPath=path;value.transcript = .init(text:value.text,duration:0.1,segments:[.init(start:0,end:0.1,text:value.text)],model:"Authored fixture; no inference")
        try store.insert(value);return value
    }
    private func sessionCycles(_ count:Int=4)throws {
        for _ in 0..<count {
            for step in [try ready(sa),try ready(sb)] {
                guard case .transferred=step else {throw OSwindError.unavailable("Authored session service did not transfer: \(step)")}
            }
        }
    }
    private func currentSessionSource(_ store:MemoryStore,text:String)throws->RecordedMeetingSource {
        for source in try store.recordedMeetingPage().sources {if try store.recordedMeetingEvidence(source).text==text {return source}}
        throw OSwindError.unavailable("Authored recording source was not delivered in \(store.root.lastPathComponent): \(text)")
    }
    func testRecordingSessionServiceLateClipCalendarAndForeignRawIDStayBoundToExactOrigin()throws {
        for store in [a!,b!] {var settings=AppSettings.load(root:store.root);settings.retainAudio=true;try settings.save(root:store.root)}
        print("RECORDING_SESSION_PHASE initial-name")
        let first=try sessionClip("first-authored-clip",0,store:a)
        let source=try currentSessionSource(a,text:first.text),name=try a.saveRecordedMeetingName("Launch review",for:source)
        try sessionCycles()
        let remote=try currentSessionSource(b,text:first.text),before=try b.recordedMeetingDetails(for:remote)
        XCTAssertEqual(before.map(\.name),["Launch review"])
        let remoteFirst=try b.recordedMeetingEvidence(remote);XCTAssertNotEqual(remoteFirst.audioSessionID,first.audioSessionID)
        XCTAssertEqual(try Data(contentsOf:b.root.appendingPathComponent(XCTUnwrap(remoteFirst.audioPath))),sessionWave())
        print("RECORDING_SESSION_PHASE late-clip-calendar-and-foreign-origin")
        let foreign=try sessionClip("foreign-authored-clip",0,store:b)
        let late=try sessionClip("late-authored-clip",10,store:a)
        var settings=AppSettings.load(root:a.root);settings.meetings.enabled=true;settings.meetings.boundLibrary=try a.authorizeMeetingLibrary();settings.meetings.calendarIDs=["authored-calendar"];try settings.save(root:a.root)
        let event=try MeetingOccurrence(calendarID:"authored-calendar",seriesID:"authored-series",start:first.timestamp,end:first.timestamp.addingTimeInterval(60),title:"Omitted event title",participants:["Omitted attendee"],joinURL:URL(string:"https://authored.invalid/omitted-join"))
        let calendar=try RecordingCalendarLink(event:event,libraryIdentity:XCTUnwrap(a.meetingLibraryIdentity()))
        let current=try currentSessionSource(a,text:first.text),named=try XCTUnwrap(a.recordedMeetingDetails(for:current).first)
        XCTAssertEqual(named.id,name.id)
        _=try a.setRecordedMeetingCalendar(calendar,for:current,replacing:named,admit:{})
        try sessionCycles()
        print("RECORDING_SESSION_PHASE verify-both-libraries")
        for store in [a!,b!] {
            let localFirst=try currentSessionSource(store,text:first.text),localLate=try currentSessionSource(store,text:late.text),localForeign=try currentSessionSource(store,text:foreign.text)
            let firstName=try XCTUnwrap(store.recordedMeetingDetails(for:localFirst).first),lateNames=try store.recordedMeetingDetails(for:localLate)
            XCTAssertEqual(firstName.name,"Launch review");XCTAssertEqual(firstName.details.calendar,calendar);XCTAssertEqual(lateNames.map(\.id),[firstName.id])
            XCTAssertTrue(try store.recordedMeetingDetails(for:localForeign).isEmpty,"Equal raw session IDs from different origins cannot inherit a recording name")
            let groups=RecordedMeetingPlanner.group(try store.recordedMeetingPage().sources);XCTAssertEqual(groups.count,2);XCTAssertEqual(groups.map {$0.sources.count}.sorted(),[1,2])
            let original=try store.recordedMeetingEvidence(localFirst);XCTAssertEqual(original.text,first.text);XCTAssertEqual(original.title,first.title)
            XCTAssertEqual(try Data(contentsOf:store.root.appendingPathComponent(XCTUnwrap(original.audioPath))),sessionWave())
            let metadata=try XCTUnwrap(store.get(firstName.id)),encoded=String(decoding:try JSONEncoder().encode(metadata),as:UTF8.self)
            for omitted in [event.title,"Omitted attendee","omitted-join"] {XCTAssertFalse(encoded.contains(omitted))}
        }
        XCTAssertFalse(calendar.matches(event,libraryIdentity:try b.authorizeMeetingLibrary()),"Transported Calendar data cannot authorize another library")
    }
    func testRecordingSessionServiceConcurrentNamesRemainConflictedUntilReviewedRemoval()throws {
        for store in [a!,b!] {var settings=AppSettings.load(root:store.root);settings.retainAudio=true;try settings.save(root:store.root)}
        let audio=try sessionClip("concurrent-authored-clip",0,store:a);try sessionCycles()
        let local=try currentSessionSource(a,text:audio.text),remote=try currentSessionSource(b,text:audio.text)
        let first=try a.saveRecordedMeetingName("Producer review",for:local)
        _=try b.saveRecordedMeetingName("Receiver review",for:remote)
        // Both local writes precede either network tick: distinct definitions
        // are concurrent, rather than a scripted sequential rename.
        try sessionCycles()
        let originalIdentity=try sa.cache.catalog.localIdentity(.source,primary:[.text(Data(first.id.utf8))]),originalKey=try originalIdentity.key
        for store in [a!,b!] {
            let source=try currentSessionSource(store,text:audio.text),names=try store.recordedMeetingDetails(for:source)
            XCTAssertEqual(Set(names.map(\.name)),["Producer review","Receiver review"]);XCTAssertEqual(names.count,2)
            let summary=try store.recordedMeetingSessionNames(for:[source],at:store.recordedMeetingRevision())[source.sessionKey]
            XCTAssertEqual(summary?.hasConflicts,true);XCTAssertNil(summary?.name)
            XCTAssertThrowsError(try store.saveRecordedMeetingName("Must review the conflict",for:source))
            XCTAssertEqual(try store.recordedMeetingDetails(for:source).count,2)
        }
        let source=try currentSessionSource(b,text:audio.text),chosen=try XCTUnwrap(b.recordedMeetingDetails(for:source).first {$0.name=="Producer review"})
        _=try b.removeRecordedMeetingName(chosen,for:source);try sessionCycles()
        for (store,cache) in [(a!,sa.cache),(b!,sb.cache)] {
            let source=try currentSessionSource(store,text:audio.text)
            XCTAssertEqual(try store.recordedMeetingDetails(for:source).map(\.name),["Receiver review"])
            let summary=try store.recordedMeetingSessionNames(for:[source],at:store.recordedMeetingRevision())[source.sessionKey]
            XCTAssertEqual(summary?.name,"Receiver review");XCTAssertEqual(summary?.hasConflicts,false)
            XCTAssertEqual(try store.recordedMeetingEvidence(source).text,audio.text)
            XCTAssertTrue(try cache.journal.state(for:originalKey).isDeleted)
        }
    }
    func testRecordingSessionServiceRestoredPeerCanExplicitlyReenrollWithoutLosingScope()throws {
        try reviewedSessionRestore(producer:false)
    }
    func testRecordingSessionServiceRestoredCreatorKeepsItsPublicSessionAcrossNewEnrollment()throws {
        try reviewedSessionRestore(producer:true)
    }
    func testRecordingSessionRestoredCreatorReturnedEditStaysOneNativeSession()throws {
        try reviewedSessionRestore(producer:true,returnEdit:true)
    }
    func testRecordingSessionRestoredCreatorNewClipKeepsPublicSession()throws {
        try reviewedSessionRestore(producer:true,lateClip:true)
    }
    private func reviewedSessionRestore(producer:Bool,returnEdit:Bool=false,lateClip:Bool=false)throws {
        for store in [a!,b!] {var settings=AppSettings.load(root:store.root);settings.retainAudio=true;try settings.save(root:store.root)}
        let first=try sessionClip("restored-first-authored",0,store:a),late=try sessionClip("restored-late-authored",10,store:a)
        let source=try currentSessionSource(a,text:first.text);_=try a.saveRecordedMeetingName("Restored session review",for:source);try sessionCycles()
        let backupStore=producer ? a!:b!
        let peerSource=try currentSessionSource(backupStore,text:first.text),peerScope=try backupStore.recordingScope(for:peerSource)
        XCTAssertEqual(try backupStore.search(.init(recordingScope:peerScope),mode:.keyword).count,2)
        try sa.stop();sa.inbox.close();sa.transport.close();try sb.stop();sb.inbox.close();sb.transport.close()
        let archive=root.appendingPathComponent("reviewed-peer.oswindbackup"),destination=root.appendingPathComponent("restored-peer")
        let receipt=try LibraryBackup.create(store:backupStore,destination:archive);_=try LibraryBackup.restore(archive,to:destination,expectedFingerprint:receipt.archiveFingerprint)
        let restored=try MemoryStore(root:destination);defer {try? restored.close()}
        let restoredSource=try currentSessionSource(restored,text:first.text),restoredScope=try restored.recordingScope(for:restoredSource)
        XCTAssertEqual(restoredScope,peerScope);XCTAssertEqual(try restored.recordedMeetingDetails(for:restoredSource).map(\.name),["Restored session review"])
        XCTAssertEqual(try restored.search(.init(recordingScope:restoredScope),mode:.keyword).count,2)
        try transportRestoredRecording(restored,first:first.text,late:late.text,returnEdit:returnEdit,lateClip:lateClip)
    }
    private func transportRestoredRecording(_ restored:MemoryStore,first:String,late:String,returnEdit:Bool=false,lateClip:Bool=false)throws {
        let other=try MemoryStore(root:root.appendingPathComponent("new-peer"));defer {try? other.close()}
        for store in [restored,other] {var settings=AppSettings.load(root:store.root);settings.retainAudio=true;try settings.save(root:store.root)}
        let state=root.appendingPathComponent("reenrollment-state"),pc=try PersonalSyncPairing(store:restored,stateRoot:state,machine:machine,storage:storage),pd=try PersonalSyncPairing(store:other,stateRoot:state,machine:machine,storage:storage);defer {pc.close();pd.close()}
        XCTAssertEqual(try pc.status().phase,.unconfigured);XCTAssertEqual(try pd.status().phase,.unconfigured)
        _=try pc.createGroup(deviceName:"Restored owner")
        let request=try XCTUnwrap(pd.requestJoin(deviceName:"New peer").request),review=try pc.reviewRequest(request),response=try pc.approve(review)
        _=try pd.acceptResponse(response,trustedRootFingerprint:XCTUnwrap(pc.status().rootFingerprint))
        let shared=root.appendingPathComponent("reenrolled-shared"),sc=try pc.prepareAnchoredService(shared:shared,createShared:true),sd=try pd.prepareAnchoredService(shared:shared,createShared:false)
        defer {try? sc.stop();sc.inbox.close();sc.transport.close();try? sd.stop();sd.inbox.close();sd.transport.close()}
        try sc.installNativeWriterAdmission();try sd.installNativeWriterAdmission()
        print("RECORDING_SESSION_PHASE reviewed-peer-reenrollment")
        do {
            for _ in 0..<6 {for step in [try ready(sc),try ready(sd)] {guard case .transferred=step else {throw OSwindError.unavailable("Reviewed restored service is not transferring: \(step)")}}}
        }catch {XCTFail("Reviewed restored recording sessions must support explicit new-group transport: \(error)");return}
        let delivered=try currentSessionSource(other,text:first),deliveredLate=try currentSessionSource(other,text:late),scope=try other.recordingScope(for:delivered)
        XCTAssertEqual(try other.recordedMeetingDetails(for:delivered).map(\.name),["Restored session review"])
        XCTAssertEqual(try other.recordedMeetingDetails(for:deliveredLate).map(\.name),["Restored session review"])
        XCTAssertEqual(try other.search(.init(recordingScope:scope),mode:.keyword).count,2)
        for reference in [delivered,deliveredLate] {
            let memory=try other.recordedMeetingEvidence(reference);XCTAssertEqual(try Data(contentsOf:other.root.appendingPathComponent(XCTUnwrap(memory.audioPath))),sessionWave())
        }
        if returnEdit || lateClip {
            let original=try currentSessionSource(restored,text:first),native=try XCTUnwrap(restored.recordedMeetingEvidence(original).audioSessionID)
            func exchange()throws {
                for _ in 0..<6 {for step in [try ready(sc),try ready(sd)] {guard case .transferred=step else {throw OSwindError.unavailable("Post-restore session transfer differs: \(step)")}}}
            }
            if returnEdit {
                try other.setFavorite(delivered.memoryID,value:true);try exchange()
                let current=try currentSessionSource(restored,text:first),groups=RecordedMeetingPlanner.group(try restored.recordedMeetingPage().sources)
                XCTAssertEqual(try restored.recordedMeetingEvidence(current).audioSessionID.map {Data($0.utf8)},Data(native.utf8))
                XCTAssertEqual(groups.count,1);XCTAssertEqual(groups.first?.sources.count,2)
                XCTAssertEqual(try restored.recordedMeetingDetails(for:current).map(\.name),["Restored session review"])
                XCTAssertEqual(try restored.search(.init(recordingScope:restored.recordingScope(for:current)),mode:.keyword).count,2)
            }
            if lateClip {
                let added=try sessionClip("post-restore-new-clip",20,store:restored,session:native);try exchange()
                let current=try currentSessionSource(other,text:first),newClip=try currentSessionSource(other,text:added.text),groups=RecordedMeetingPlanner.group(try other.recordedMeetingPage().sources)
                XCTAssertEqual(groups.count,1);XCTAssertEqual(groups.first?.sources.count,3)
                XCTAssertEqual(try other.recordedMeetingDetails(for:newClip).map(\.name),["Restored session review"])
                XCTAssertEqual(try other.search(.init(recordingScope:other.recordingScope(for:current)),mode:.keyword).count,3)
            }
        }
    }
    func testRecordingSessionVerifiedNativeOpenExtendsOnlyMissingPublicTableGuards()throws {
        // Synthetic migration boundary using a live enrolled fixture. This is
        // not labeled an archive produced by an older binary.
        try a.withRoutineDatabase {db in
            for (name,sql) in RecordingSessionContinuity.schemas where sql.hasPrefix("CREATE TRIGGER ") {try db.execute("DROP TRIGGER "+name)}
            try db.execute("DROP TABLE recording_session_continuity; DROP TABLE recording_session_continuity_state")
        }
        try reopenA()
        try a.withRoutineDatabase {db in
            XCTAssertTrue(try RecordingSessionContinuity.available(db))
            XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM sqlite_master WHERE type='trigger' AND name GLOB 'sync_native_writer_recording_session_continuity*'"),6)
        }
        try a.insert(Memory(id:"post-public-migration",text:"Verified native write after public schema extension"))
        _=try ready(sa)
    }
    func testRecordingSessionNativeOpenRefusesPartialNewTableGuardWithoutRepair()throws {
        try a.withRoutineDatabase {try $0.execute("DROP TRIGGER sync_native_writer_recording_session_continuity_insert")}
        XCTAssertThrowsError(try MemoryStore(root:a.root,recoveryReadOnly:false,nativeWriterEnvironment:environment))
    }
    func testRecordingSessionServiceActualLegacyPeerArchiveCanReenrollWithPublicTokensOnly()throws {
        guard let path=ProcessInfo.processInfo.environment["OSWIND_TEST_RECORDING_LEGACY_ARCHIVE"] else {throw XCTSkip("Set an actual preserved pre-continuity peer archive; never synthesize an old schema")}
        let archive=URL(fileURLWithPath:path),review=try LibraryBackup.inspect(archive,workspaceParent:root)
        XCTAssertEqual(review.sourceSchema,35)
        let original=try BackupDatabase(archive.appendingPathComponent("memory.sqlite"));defer {original.close()}
        let db=RoutineDatabase(handle:original.handle!)
        XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM sqlite_master WHERE name LIKE 'recording_session_continuity%'"),0)
        XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM personal_sync_version_sessions"),2)
        try JSONEncoder().encode(review).write(to:root.appendingPathComponent("actual-legacy-archive-review.json"))
        let destination=root.appendingPathComponent("restored-actual-legacy-peer")
        _=try LibraryBackup.restore(archive,to:destination,expectedFingerprint:review.archiveFingerprint)
        let restored=try MemoryStore(root:destination);defer {try? restored.close()}
        let first="Authored speech restored-first-authored",late="Authored speech restored-late-authored",source=try currentSessionSource(restored,text:first)
        XCTAssertEqual(try restored.recordedMeetingDetails(for:source).map(\.name),["Restored session review"])
        XCTAssertEqual(try restored.search(.init(recordingScope:restored.recordingScope(for:source)),mode:.keyword).count,2)
        try restored.withRoutineDatabase {db in
            XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM recording_session_continuity"),2)
            XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM sqlite_master WHERE name IN ('personal_sync_identities','personal_sync_version_sessions')"),0)
            XCTAssertEqual(try db.eraseCount("SELECT enabled FROM personal_sync_capture"),0)
        }
        try transportRestoredRecording(restored,first:first,late:late)
    }
    func testRecordingSessionAliasReadDoesNotActivateAnUnconfiguredLibrary()throws {
        let local=try MemoryStore(root:root.appendingPathComponent("unconfigured-recordings"));defer {try? local.close()}
        let audio=try sessionClip("standalone-authored",0,store:local),source=try currentSessionSource(local,text:audio.text)
        _=try local.saveRecordedMeetingName("Local recording name",for:source)
        let revision=try local.recordedMeetingRevision()
        try local.withRoutineDatabase {db in
            // Native stores already contain dormant capture/change tables.
            // Reads must preserve that state and must not install a catalog.
            let before=try db.eraseCount("SELECT count(*) FROM sqlite_master WHERE name LIKE 'personal_sync_%'"),changes=sqlite3_total_changes(db.handle)
            XCTAssertEqual(try db.eraseCount("SELECT enabled FROM personal_sync_capture WHERE singleton=1"),0)
            XCTAssertEqual(try db.eraseCount("SELECT count(*) FROM sqlite_master WHERE name IN ('personal_sync_identities','personal_sync_identity_current')"),0)
            sqlite3_set_authorizer(db.handle,{_,action,_,_,_,_ in [SQLITE_INSERT,SQLITE_UPDATE,SQLITE_DELETE].contains(action) ? SQLITE_DENY:SQLITE_OK},nil)
            defer {sqlite3_set_authorizer(db.handle,nil,nil)}
            XCTAssertEqual(try local.recordedMeetingDetails(for:source).map(\.name),["Local recording name"])
            XCTAssertEqual(try local.recordedMeetingSessionNames(for:[source],at:revision)[source.sessionKey]?.name,"Local recording name")
            XCTAssertEqual(try db.eraseCount("SELECT count(*) FROM sqlite_master WHERE name LIKE 'personal_sync_%'"),before)
            XCTAssertEqual(try db.eraseCount("SELECT enabled FROM personal_sync_capture WHERE singleton=1"),0);XCTAssertEqual(sqlite3_total_changes(db.handle),changes)
        }
    }
    func testRecordingSessionAliasesStayReadOnlyAt512AndRejectChangedNativeFrames()throws {
        var settings=AppSettings.load(root:a.root);settings.retainAudio=true;try settings.save(root:a.root)
        let count=512
        for index in 0..<count {_=try sessionClip("alias-source-\(index)",Double(index),store:a,session:"authored-independent-session-\(index)")}
        // Actual source registration/export first; no test-created identity is
        // used as permission or inferred from a title, timestamp or hash.
        _=try ready(sa)
        let page=try a.recordedMeetingPage(limit:512);XCTAssertEqual(page.sources.count,count)
        for source in page.sources {
            let identity=try sa.cache.catalog.localIdentity(.source,primary:[.text(Data(source.memoryID.utf8))]),token=try SyncSessionToken(origin:identity.origin,localID:source.recordingID)
            var label=Memory(id:"wire-label-"+source.memoryID,kind:.recordingMetadata,app:"OSwind",title:"Name "+source.memoryID,text:"User-authored label")
            label.recordingDetails = .init(scope:try .init(session:token));try a.insert(label)
        }
        let current=try a.recordedMeetingPage(limit:512),revision=try a.recordedMeetingRevision()
        try a.withRoutineDatabase {db in
            let before=sqlite3_total_changes(db.handle)
            sqlite3_set_authorizer(db.handle,{_,action,table,_,_,_ in
                if [SQLITE_INSERT,SQLITE_UPDATE,SQLITE_DELETE].contains(action) {return SQLITE_DENY}
                if action==SQLITE_READ,let table,String(cString:table)=="memories" {return SQLITE_DENY}
                return SQLITE_OK
            },nil)
            defer {sqlite3_set_authorizer(db.handle,nil,nil)}
            let summaries=try a.recordedMeetingSessionNames(for:current.sources,at:revision);XCTAssertEqual(summaries.count,count)
            for source in current.sources {XCTAssertEqual(summaries[source.sessionKey]?.name,"Name "+source.memoryID);XCTAssertEqual(summaries[source.sessionKey]?.hasConflicts,false)}
            XCTAssertEqual(sqlite3_total_changes(db.handle),before)
        }
        let first=try XCTUnwrap(current.sources.first),identity=try sa.cache.catalog.localIdentity(.source,primary:[.text(Data(first.memoryID.utf8))]),frame=try SyncIdentityCatalog.keyFrame(.source,[.text(Data(first.memoryID.utf8))])
        try a.withRoutineDatabase {db in
            let row=try db.statement("UPDATE personal_sync_identities SET key_frame=NULL WHERE object_digest=?");defer {sqlite3_finalize(row)};db.bind(row,1,try identity.key.digest);try db.done(row);XCTAssertEqual(sqlite3_changes(db.handle),1)
        }
        XCTAssertThrowsError(try a.recordedMeetingSessionNames(for:current.sources,at:revision))
        XCTAssertThrowsError(try a.recordedMeetingDetails(for:first))
        try a.withRoutineDatabase {db in
            let row=try db.statement("UPDATE personal_sync_identities SET key_frame=? WHERE object_digest=?");defer {sqlite3_finalize(row)}
            _=frame.withUnsafeBytes {sqlite3_bind_blob(row,1,$0.baseAddress,Int32(frame.count),db.transient)};db.bind(row,2,try identity.key.digest);try db.done(row)
        }
        XCTAssertEqual(try a.recordedMeetingSessionNames(for:current.sources,at:revision).count,count)
    }

    func testRecordingSessionPeerNameIsErasedLocallyWithLastClipWhilePeerIsOffline()throws {
        for store in [a!,b!] {var settings=AppSettings.load(root:store.root);settings.retainAudio=true;try settings.save(root:store.root)}
        let owned=try sessionClip("erase-owned-last",0,store:a);try sessionCycles()
        let received=try currentSessionSource(b,text:owned.text)
        _=try b.saveRecordedMeetingName("Peer-authored recording label",for:received)
        let unrelated=try sessionClip("erase-other-origin",100,store:b),other=try currentSessionSource(b,text:unrelated.text)
        _=try b.saveRecordedMeetingName("Unrelated origin label",for:other);try sessionCycles()
        let current=try currentSessionSource(a,text:owned.text),foreign=try currentSessionSource(a,text:unrelated.text)
        let name=try XCTUnwrap(a.recordedMeetingDetails(for:current).first)
        XCTAssertEqual(name.name,"Peer-authored recording label")
        XCTAssertEqual(try a.recordedMeetingDetails(for:foreign).map(\.name),["Unrelated origin label"])
        try sb.stop();sb.inbox.close();sb.transport.close()
        // Preserve the actual before-state inputs, including WAV bytes, before
        // exercising real local erasure. No remote derived tombstone can help.
        _=try LibraryBackup.create(store:a,destination:root.appendingPathComponent("before-local-session-erase.oswindbackup"))
        let scope=HistoryErasureScope(start:owned.timestamp.addingTimeInterval(-1),end:owned.timestamp.addingTimeInterval(1),kind:.audio),preview=try a.previewErasure(scope)
        XCTAssertEqual(preview.sources,2,"The reviewed local erasure must include the peer-authored name of its last recording clip")
        _=try a.eraseHistory(scope,expectedToken:preview.token)
        XCTAssertNil(try a.get(current.memoryID));XCTAssertNil(try a.get(name.id),"Local erasure cannot depend on an offline peer to retire this associated metadata")
        let remaining=try currentSessionSource(a,text:unrelated.text)
        XCTAssertEqual(try a.recordedMeetingDetails(for:remaining).map(\.name),["Unrelated origin label"])
        XCTAssertEqual(try Data(contentsOf:a.root.appendingPathComponent(XCTUnwrap(a.recordedMeetingEvidence(remaining).audioPath))),sessionWave())
    }

    func testRecordingSessionPeerLabelSurvivesPartialErasureAndRetiresWithLastClipOffline()throws {
        for store in [a!,b!] {var settings=AppSettings.load(root:store.root);settings.retainAudio=true;try settings.save(root:store.root)}
        let first=try sessionClip("partial-first",0,store:a),late=try sessionClip("partial-last",10,store:a);try sessionCycles()
        _=try b.saveRecordedMeetingName("Peer label across two clips",for:currentSessionSource(b,text:first.text));try sessionCycles()
        try sb.stop();sb.inbox.close();sb.transport.close()
        let firstRequest=HistoryErasureScope(start:Date(timeIntervalSince1970:1_699_999_999),end:Date(timeIntervalSince1970:1_700_000_001),kind:.audio)
        let firstPreview=try a.previewErasure(firstRequest);XCTAssertEqual(firstPreview.sources,1);_=try a.eraseHistory(firstRequest,expectedToken:firstPreview.token)
        XCTAssertNil(try a.get(first.id));XCTAssertEqual(try a.recordedMeetingDetails(for:currentSessionSource(a,text:late.text)).map(\.name),["Peer label across two clips"])
        let lastRequest=HistoryErasureScope(start:Date(timeIntervalSince1970:1_700_000_009),end:Date(timeIntervalSince1970:1_700_000_011),kind:.audio)
        let lastPreview=try a.previewErasure(lastRequest);XCTAssertEqual(lastPreview.sources,2);_=try a.eraseHistory(lastRequest,expectedToken:lastPreview.token)
        XCTAssertNil(try a.get(late.id));try a.withRoutineDatabase {XCTAssertEqual(try $0.eraseCount("SELECT COUNT(*) FROM memories WHERE kind='recording-metadata'"),0)}
    }
    func testRecordingSessionPeerEditKeepsCreatorsNativeSessionAndFullScope()throws {
        for store in [a!,b!] {var settings=AppSettings.load(root:store.root);settings.retainAudio=true;try settings.save(root:store.root)}
        let first=try sessionClip("roundtrip-first",0,store:a),late=try sessionClip("roundtrip-late",10,store:a)
        let initial=try currentSessionSource(a,text:first.text);_=try a.saveRecordedMeetingName("Roundtrip recording",for:initial);try sessionCycles()
        let received=try currentSessionSource(b,text:first.text);try b.setFavorite(received.memoryID,value:true);try sessionCycles()
        for store in [a!,b!] {
            let page=try store.recordedMeetingPage(),groups=RecordedMeetingPlanner.group(page.sources)
            XCTAssertEqual(groups.count,1,"An audio update returning to its creator cannot split one recording into raw and wire-projected groups")
            XCTAssertEqual(groups.first?.sources.count,2)
            let source=try currentSessionSource(store,text:first.text),other=try currentSessionSource(store,text:late.text)
            XCTAssertTrue(try store.recordedMeetingEvidence(source).favorite)
            XCTAssertEqual(try store.recordedMeetingDetails(for:source).map(\.name),["Roundtrip recording"])
            XCTAssertEqual(try store.recordedMeetingDetails(for:other).map(\.name),["Roundtrip recording"])
            let scope=try store.recordingScope(for:source);XCTAssertEqual(try store.search(.init(recordingScope:scope),mode:.keyword).count,2)
        }
        XCTAssertEqual(try a.get(first.id)?.audioSessionID,first.audioSessionID,"Creator-native identity is preserved only when it encodes the admitted exact wire session")
    }

}
