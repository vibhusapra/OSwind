import XCTest
import CSQLite
@testable import OSwindCore

final class RecordingSessionContinuityTests:XCTestCase {
    private var root:URL!,store:MemoryStore!,preserve=false
    private let origin="00000000-0000-0000-0000-000000007401"
    override func setUpWithError()throws {
        var parent=FileManager.default.temporaryDirectory
        if let path=ProcessInfo.processInfo.environment["OSWIND_TEST_RECORDING_SESSION_ROOT"] {
            let attributes=try FileManager.default.attributesOfItem(atPath:path)
            guard path.hasPrefix("/"),attributes[.type] as? FileAttributeType == .typeDirectory else {throw OSwindError.invalid("Use an owned absolute recording fixture directory")}
            parent=URL(fileURLWithPath:path);preserve=true
        }
        root=parent.appendingPathComponent("owned-session-continuity-"+UUID().uuidString)
        store=try MemoryStore(root:root.appendingPathComponent("library"))
    }
    override func tearDownWithError()throws {try store?.close();if !preserve,let root {try FileManager.default.removeItem(at:root)}}
    private func audio(_ id:String="owned-audio",session:String="native-\0-e\u{301}")throws->Memory {
        var value=Memory(id:id,timestamp:Date(timeIntervalSince1970:100),kind:.audio,app:"Owned",title:"Authored",text:"Authored transcript "+id)
        value.audioSessionID=session;try store.insert(value);return value
    }
    private func retain(_ memory:Memory,token:SyncSessionToken?=nil)throws->SyncSessionToken {
        let token=try token ?? SyncSessionToken(origin:origin,localID:XCTUnwrap(memory.audioSessionID))
        try store.withRoutineDatabase {db in try SyncChangeCapture.transaction(db) {try RecordingSessionContinuity.retain(db,memory:memory,token:token)}};return token
    }
    func testPublicContinuityReadDeniesCanonicalPayloadAndAllWritesWithoutActivatingSync()throws {
        let memory=try audio(),before=try SyncProtocolLimits.encode(memory),token=try retain(memory)
        try store.withRoutineDatabase {db in
            let changes=sqlite3_total_changes(db.handle),schema=try db.eraseCount("PRAGMA schema_version")
            sqlite3_set_authorizer(db.handle,{_,action,table,_,_,_ in
                if [SQLITE_INSERT,SQLITE_UPDATE,SQLITE_DELETE].contains(action) {return SQLITE_DENY}
                if action==SQLITE_READ,let table,String(cString:table)=="memories" {return SQLITE_DENY};return SQLITE_OK
            },nil);defer {sqlite3_set_authorizer(db.handle,nil,nil)}
            XCTAssertEqual(try RecordingSessionContinuity.tokens([(memory.id,memory.audioSessionID!)],db:db)[Data(memory.id.utf8)],token)
            XCTAssertEqual(try RecordingSessionContinuity.rawSessionTokens([("new-byte-exact-member",memory.audioSessionID!)],db:db)[Data("new-byte-exact-member".utf8)],token)
            XCTAssertTrue(try RecordingSessionContinuity.rawSessionTokens([("new-byte-exact-member","native-\0-\u{e9}")],db:db).isEmpty)
            XCTAssertThrowsError(try RecordingSessionContinuity.tokens([(memory.id,"native-\0-\u{e9}")],db:db))
            XCTAssertTrue(try RecordingSessionContinuity.tokens([("other-source",memory.audioSessionID!)],db:db).isEmpty)
            XCTAssertThrowsError(try RecordingSessionContinuity.tokens(Array(repeating:(memory.id,memory.audioSessionID!),count:513),db:db))
            XCTAssertEqual(try db.eraseCount("PRAGMA schema_version"),schema);XCTAssertEqual(sqlite3_total_changes(db.handle),changes)
            XCTAssertEqual(try db.eraseCount("SELECT enabled FROM personal_sync_capture"),0)
            XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM sqlite_master WHERE name='personal_sync_identities'"),0)
        }
        XCTAssertEqual(try SyncProtocolLimits.encode(XCTUnwrap(store.get(memory.id))),before)
    }
    func testByteLongNativeSourceIDWithinProtocolBoundRetainsItsExactEvidence()throws {
        let id="q"+String(repeating:"\u{301}",count:3000),memory=try audio(id),token=try retain(memory)
        XCTAssertGreaterThan(id.utf8.count,4096);XCTAssertLessThan(id.count,200)
        try store.withRoutineDatabase {db in
            XCTAssertEqual(try RecordingSessionContinuity.tokens([(id,memory.audioSessionID!)],db:db)[Data(id.utf8)],token)
            XCTAssertThrowsError(try RecordingSessionContinuity.tokens([(id,memory.audioSessionID!),(id,"different-session")],db:db))
        }
        XCTAssertEqual(try store.get(id)?.evidenceHash,memory.evidenceHash)
    }
    func testCompatibleSQLUpdatePreservesSessionButRegroupDeleteAndRecreationInvalidateIt()throws {
        var memory=try audio();let token=try retain(memory)
        memory.favorite=true
        try store.withRoutineDatabase {db in
            let row=try db.statement("UPDATE memories SET favorite=1,payload=? WHERE id=?");defer {sqlite3_finalize(row)}
            let payload=try SyncProtocolLimits.encode(memory);_ = payload.withUnsafeBytes {sqlite3_bind_blob(row,1,$0.baseAddress,Int32(payload.count),db.transient)};db.bind(row,2,memory.id);try db.done(row)
            XCTAssertEqual(try RecordingSessionContinuity.tokens([(memory.id,memory.audioSessionID!)],db:db)[Data(memory.id.utf8)],token)
        }
        memory.audioSessionID="changed-session"
        try store.withRoutineDatabase {db in
            let row=try db.statement("UPDATE memories SET payload=? WHERE id=?");defer {sqlite3_finalize(row)}
            let payload=try SyncProtocolLimits.encode(memory);_ = payload.withUnsafeBytes {sqlite3_bind_blob(row,1,$0.baseAddress,Int32(payload.count),db.transient)};db.bind(row,2,memory.id);try db.done(row)
            XCTAssertTrue(try RecordingSessionContinuity.tokens([(memory.id,memory.audioSessionID!)],db:db).isEmpty)
        }
        _=try retain(memory)
        try store.withRoutineDatabase {db in
            try db.execute("DELETE FROM memories WHERE id='owned-audio'")
            XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM recording_session_continuity"),0);try RecordingSessionContinuity.checkAccounting(db)
        }
        try store.insert(memory)
        try store.withRoutineDatabase {XCTAssertTrue(try RecordingSessionContinuity.tokens([(memory.id,memory.audioSessionID!)],db:$0).isEmpty)}
        _=try retain(memory)
        try store.withRoutineDatabase {db in
            // Prove this metadata's delete trigger also works for a compatible
            // SQL writer without FK enforcement. Other derived indexes are not
            // claimed healthy under that intentionally degraded connection.
            try db.execute("PRAGMA foreign_keys=OFF; DELETE FROM memories WHERE id='owned-audio'; PRAGMA foreign_keys=ON")
            XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM recording_session_continuity"),0);try RecordingSessionContinuity.checkAccounting(db)
        }
    }
    func testFullContinuityQuotaRollsBackAndDoesNotPreventNativeErasure()throws {
        let first=try audio(),token=try retain(first),second=try audio("owned-second",session:"second-session")
        try store.withRoutineDatabase {db in
            let used=try db.eraseCount("SELECT used_bytes FROM recording_session_continuity_state")
            try db.execute("UPDATE recording_session_continuity_state SET budget=used_bytes+1")
            XCTAssertThrowsError(try SyncChangeCapture.transaction(db) {try RecordingSessionContinuity.retain(db,memory:second,token:SyncSessionToken(origin:origin,localID:second.audioSessionID!))})
            XCTAssertEqual(try db.eraseCount("SELECT used_bytes FROM recording_session_continuity_state"),used)
            XCTAssertEqual(try RecordingSessionContinuity.tokens([(first.id,first.audioSessionID!)],db:db)[Data(first.id.utf8)],token)
        }
        try store.insert(Memory(id:"owned-unrelated-note",text:"Keep this unrelated source"))
        let scope=HistoryErasureScope(kind:.audio),preview=try store.previewErasure(scope)
        XCTAssertEqual(preview.sources,2);_=try store.eraseHistory(scope,expectedToken:preview.token)
        XCTAssertNil(try store.get(first.id));XCTAssertNil(try store.get(second.id));XCTAssertNotNil(try store.get("owned-unrelated-note"))
        try store.withRoutineDatabase {db in XCTAssertEqual(try db.eraseCount("SELECT used_bytes FROM recording_session_continuity_state"),0);try RecordingSessionContinuity.checkAccounting(db)}
    }
    func testRawSessionGroupLookupIsBoundedAndReadOnlyAcross2001LiveMembers()throws {
        let session="dense-native-session",token=try SyncSessionToken(origin:origin,localID:session)
        for index in 0..<2001 {let memory=try audio("dense-\(index)",session:session);_=try retain(memory,token:token)}
        let requests=(0..<512).map {(id:"new-member-\($0)",session:session)}
        try store.withRoutineDatabase {db in
            let changes=sqlite3_total_changes(db.handle)
            sqlite3_set_authorizer(db.handle,{_,action,table,_,_,_ in
                if [SQLITE_INSERT,SQLITE_UPDATE,SQLITE_DELETE].contains(action) {return SQLITE_DENY}
                if action==SQLITE_READ,let table,String(cString:table)=="memories" {return SQLITE_DENY};return SQLITE_OK
            },nil);defer {sqlite3_set_authorizer(db.handle,nil,nil)}
            let found=try RecordingSessionContinuity.rawSessionTokens(requests,db:db)
            XCTAssertEqual(found.count,512);XCTAssertTrue(found.values.allSatisfy {$0==token});XCTAssertEqual(sqlite3_total_changes(db.handle),changes)
            let plan=try db.statement("EXPLAIN QUERY PLAN SELECT memory_id FROM recording_session_continuity INDEXED BY recording_session_continuity_session WHERE native_session=? AND token>? ORDER BY token,memory_id LIMIT 1");defer {sqlite3_finalize(plan)}
            var details=[String](),code=sqlite3_step(plan)
            while code==SQLITE_ROW {details.append(db.text(plan,3));code=sqlite3_step(plan)}
            XCTAssertEqual(code,SQLITE_DONE);XCTAssertTrue(details.contains {$0.contains("COVERING INDEX recording_session_continuity_session")});XCTAssertFalse(details.contains {$0.contains("SCAN recording_session_continuity")})
        }
        let other=try audio("refused-other-origin",session:session),foreign=try SyncSessionToken(origin:"00000000-0000-0000-0000-000000007402",localID:session)
        XCTAssertThrowsError(try retain(other,token:foreign))
        try store.withRoutineDatabase {db in
            XCTAssertTrue(try RecordingSessionContinuity.tokens([(other.id,session)],db:db).isEmpty)
            XCTAssertEqual(try RecordingSessionContinuity.rawSessionTokens([(other.id,session)],db:db)[Data(other.id.utf8)],token)
        }
    }
    func testDistinctValidPublicTokensForOneNativeGroupRefuseInsteadOfChoosingARepresentative()throws {
        let first=try audio("first-origin",session:"same-native"),a=try retain(first)
        let other=try MemoryStore(root:root.appendingPathComponent("independent-origin"));defer {try? other.close()}
        var second=first;second.id="second-origin";try other.insert(second);try store.insert(second)
        let b=try SyncSessionToken(origin:"00000000-0000-0000-0000-000000007402",localID:second.audioSessionID!)
        try other.withRoutineDatabase {db in try SyncChangeCapture.transaction(db) {try RecordingSessionContinuity.retain(db,memory:second,token:b)}}
        // Inject an actual valid row from an independent library. The checksum
        // is not recreated by the test, and no production writer permits this
        // conflicting merge of public provenance for an unchanged native group.
        try other.withRoutineDatabase {source in
            let row=try source.statement("SELECT memory_id,native_session,token,checksum FROM recording_session_continuity");defer {sqlite3_finalize(row)};XCTAssertEqual(sqlite3_step(row),SQLITE_ROW)
            try store.withRoutineDatabase {db in
                let put=try db.statement("INSERT INTO recording_session_continuity VALUES(?,?,?,?)");defer {sqlite3_finalize(put)}
                for column in 0..<4 {XCTAssertEqual(sqlite3_bind_value(put,Int32(column+1),sqlite3_column_value(row,Int32(column))),SQLITE_OK)};try db.done(put)
                XCTAssertEqual(try RecordingSessionContinuity.tokens([(first.id,first.audioSessionID!)],db:db)[Data(first.id.utf8)],a)
                XCTAssertThrowsError(try RecordingSessionContinuity.rawSessionTokens([(first.id,first.audioSessionID!)],db:db))
                XCTAssertThrowsError(try RecordingSessionAliases.wireIDs([(first.id,first.audioSessionID!)],db:db))
                try RecordingSessionContinuity.checkAccounting(db)
            }
        }
    }
    func testReopenRefusesIncorrectPublicByteAccounting()throws {
        _=try retain(audio())
        try store.withRoutineDatabase {try $0.execute("UPDATE recording_session_continuity_state SET used_bytes=0")}
        try store.close();XCTAssertThrowsError(try MemoryStore(root:root.appendingPathComponent("library")))
    }
    func testChangedProtectionAndChecksumAreRefusedWithoutRepair()throws {
        let memory=try audio();_=try retain(memory)
        try store.withRoutineDatabase {db in
            let name="recording_session_continuity_immutable",sql=RecordingSessionContinuity.schemas[name]!
            try db.execute("DROP TRIGGER "+name)
            XCTAssertThrowsError(try RecordingSessionContinuity.tokens([(memory.id,memory.audioSessionID!)],db:db))
            try db.execute("UPDATE recording_session_continuity SET checksum='"+String(repeating:"0",count:64)+"'; "+sql)
            XCTAssertThrowsError(try RecordingSessionContinuity.tokens([(memory.id,memory.audioSessionID!)],db:db))
        }
    }
    func testActualEarlierPublicArchiveRestoresItsTokensWithCurrentCapacity()throws {
        guard let path=ProcessInfo.processInfo.environment["OSWIND_TEST_RECORDING_PUBLIC_ARCHIVE"] else {throw XCTSkip("Supply an actual preserved earlier public-proof archive; do not synthesize its schema")}
        let archive=URL(fileURLWithPath:path),review=try LibraryBackup.inspect(archive,workspaceParent:root),original=try BackupDatabase(archive.appendingPathComponent("memory.sqlite"));defer {original.close()}
        let db=RoutineDatabase(handle:original.handle!)
        XCTAssertEqual(try db.eraseCount("SELECT budget FROM recording_session_continuity_state"),8*1024*1024)
        XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM recording_session_continuity"),1)
        let destination=root.appendingPathComponent("restored-earlier-public")
        _=try LibraryBackup.restore(archive,to:destination,expectedFingerprint:review.archiveFingerprint)
        let restored=try MemoryStore(root:destination);defer {try? restored.close()}
        let memory=try XCTUnwrap(restored.get("owned-audio")),token=try SyncSessionToken(origin:origin,localID:XCTUnwrap(memory.audioSessionID))
        try restored.withRoutineDatabase {db in
            XCTAssertEqual(try db.eraseCount("SELECT budget FROM recording_session_continuity_state"),RecordingSessionContinuity.defaultBudget)
            XCTAssertEqual(try RecordingSessionContinuity.tokens([(memory.id,memory.audioSessionID!)],db:db)[Data(memory.id.utf8)],token)
            XCTAssertEqual(try db.eraseCount("SELECT enabled FROM personal_sync_capture"),0)
            XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM sqlite_master WHERE name IN ('personal_sync_identities','personal_sync_version_sessions')"),0)
        }
    }
    func testReviewedRestorePreservesOnlyPublicContinuityAndNativeEvidence()throws {
        let memory=try audio(),token=try retain(memory),evidence=memory.evidenceHash
        let archive=root.appendingPathComponent("public-session.oswindbackup"),receipt=try LibraryBackup.create(store:store,destination:archive),destination=root.appendingPathComponent("restored")
        _=try LibraryBackup.restore(archive,to:destination,expectedFingerprint:receipt.archiveFingerprint)
        let restored=try MemoryStore(root:destination);defer {try? restored.close()}
        XCTAssertEqual(try restored.get(memory.id)?.evidenceHash,evidence)
        try restored.withRoutineDatabase {db in
            XCTAssertEqual(try RecordingSessionContinuity.tokens([(memory.id,memory.audioSessionID!)],db:db)[Data(memory.id.utf8)],token)
            XCTAssertEqual(try db.eraseCount("SELECT enabled FROM personal_sync_capture"),0)
            XCTAssertEqual(try db.eraseCount("SELECT COUNT(*) FROM sqlite_master WHERE name IN ('personal_sync_identities','personal_sync_version_sessions','personal_sync_pairing_groups')"),0)
            try RecordingSessionContinuity.checkAccounting(db)
        }
    }
}
