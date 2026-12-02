import Foundation
import CSQLite
import Darwin
import CryptoKit

public final class MemoryStore: @unchecked Sendable {
    // Version33 fences legacy cleanup and stale initializers at the native boundary.
    public static let schemaVersion = 33
    // Enrolled35 adds writer generations; opt-in36 fences membership
    // preparations. Ordinary native content remains33.
    public static let maximumSupportedSchemaVersion = 36
    let recordedMeetingOwner=UUID()
    let incomingSourceProjection=SyncIncomingSourceProjection()
    let incomingRunProjection=SyncIncomingRunProjection()
    let incomingSourceErasure=SyncIncomingSourceErasure()
    public static let maximumRecordBytes = 128*1024*1024
    public let root: URL
    private var closeDirectory:BackupFileTree?
    let mediaRootIdentity:BackupFileStamp
    // Connection identity has its own short lock: UI lifecycle guards must not
    // wait behind SQL, imports or model inference. SQL operations still hold
    // `lock` for their complete lifetime. Never hold this lock while acquiring
    // the SQL mutex; publish nil only after the native close succeeds.
    private let connectionLock = NSLock()
    private var connection: OpaquePointer?
    private var db: OpaquePointer? {
        get { connectionLock.lock();defer {connectionLock.unlock()};return connection }
        set { connectionLock.lock();connection=newValue;if newValue==nil {historicalEvidenceCatalog=nil};connectionLock.unlock() }
    }
    private let lock = NSRecursiveLock()
    let entityScopeProjection=EntityScopeProjection()
    private var syncCaptureInstalled=false
    let nativeWriterAdmission=SyncNativeWriterAdmission()
    // Borrowed only while the store SQL lock is held; reset when it closes.
    var historicalEvidenceCatalog:HistoricalEvidenceStore?
    private var metalScopeCache: MetalScopeCache?
    private var coverageCache = [(key:MetalScopeKey,indexed:Int,total:Int)]()
    private let annCache: ANNCache
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    /// Upgrade callbacks run on the opening worker; afterCommit runs after the
    /// SQL transaction. Queue UI updates asynchronously; do not reenter this library.
    public convenience init(root: URL = Paths.data,observeUpgrade:(@Sendable (MemoryStoreUpgradePhase)->Void)?=nil) throws {
        try self.init(root:root,observeUpgrade:observeUpgrade,recoveryReadOnly:false)
    }
    /// Read-only recovery installs a data/schema authorizer for backup export.
    /// Retirement recovery verifies a quarantined owner without migrations;
    /// its typed cleanup/renewal scopes are never exposed as an app store.
    init(root:URL,observeUpgrade:(@Sendable (MemoryStoreUpgradePhase)->Void)?=nil,recoveryReadOnly:Bool,nativeWriterEnvironment:SyncNativeWriterEnvironment = .native,retirementRecovery:Bool=false,membershipRecovery:Bool=false,membershipFloorRecovery:Bool=false) throws {
        _ = try VaultAccess.context(at:root)
        let temporaryPolicy=try VaultAccess.temporaryPolicy(at:root)
        self.root = root; annCache = ANNCache(root:root)
        guard !FileManager.default.fileExists(atPath:root.appendingPathComponent("header.json").path) else { throw OSwindError.invalid("Use Restore Backup to open a backup package as a new library") }
        let existingOnly=recoveryReadOnly || retirementRecovery || membershipRecovery || membershipFloorRecovery
        if !existingOnly {try Paths.ensure(root);try Paths.ensure(root.appendingPathComponent("images"));try Paths.ensure(root.appendingPathComponent("audio"));try Paths.ensure(root.appendingPathComponent("video"))}
        let directory=try BackupFileTree(root:root.standardizedFileURL.resolvingSymlinksInPath())
        closeDirectory=directory
        mediaRootIdentity=try directory.withRootDirectory {file in var metadata=stat();guard fstat(file,&metadata)==0 else {throw OSwindError.unavailable("Cannot inspect the library directory")};return BackupFileStamp(metadata)}
        let databaseURL=(existingOnly ? directory.root:root).appendingPathComponent("memory.sqlite")
        // Foundation preserves some Darwin aliases. SQLite NOFOLLOW requires
        // the kernel canonical path, including every ancestor of the file.
        let path:String
        if existingOnly {
            var stamp=stat()
            guard lstat(databaseURL.path,&stamp)==0,stamp.st_mode & S_IFMT == S_IFREG,let resolved=realpath(databaseURL.path,nil) else {throw OSwindError.invalid("Recovery requires an existing regular native database")}
            defer {free(resolved)};path=String(cString:resolved)
        }else {path=databaseURL.path}
        guard sqlite3_open_v2(path, &db, (existingOnly ? 0:SQLITE_OPEN_CREATE) | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX | (existingOnly ? SQLITE_OPEN_NOFOLLOW:0), nil) == SQLITE_OK else {
            let code=sqlite3_extended_errcode(db);sqlite3_close(db);db=nil
            throw OSwindError.database("Cannot open memory store (SQLite \(code))")
        }
        sqlite3_busy_timeout(db, 5000)
        let versionStatement = try prepare("PRAGMA user_version")
        let version = sqlite3_step(versionStatement) == SQLITE_ROW ? sqlite3_column_int(versionStatement,0) : Int32.max; sqlite3_finalize(versionStatement)
        guard version <= Int32(Self.maximumSupportedSchemaVersion) else { sqlite3_close(db); db = nil; throw OSwindError.unavailable("This memory store was created by a newer OSwind version. Update OSwind before opening it.") }
        if recoveryReadOnly {
            do {
                guard version>=33 else {throw OSwindError.invalid("Recovery export requires a current native library; restore older archives through Backup Restore")}
                try exec("PRAGMA trusted_schema=OFF; PRAGMA temp_store=\(temporaryPolicy.rawValue); PRAGMA cache_size=-4096;")
                try RecordingScopeSQL.register(RoutineDatabase(handle:db!));try NativeMediaSchema.register(RoutineDatabase(handle:db!))
                try LibraryRecovery.installReadAdmission(RoutineDatabase(handle:db!))
                return
            }catch {sqlite3_close(db);db=nil;throw error}
        }
        do {try RecordingScopeSQL.register(RoutineDatabase(handle:db!));try NativeMediaSchema.register(RoutineDatabase(handle:db!));try SyncChangeCapture.register(on:RoutineDatabase(handle:db!));try SyncWithheldWork.register(RoutineDatabase(handle:db!));try SyncIncomingSourceProjection.register(RoutineDatabase(handle:db!),permit:incomingSourceProjection);try SyncIncomingRunProjection.register(RoutineDatabase(handle:db!),permit:incomingRunProjection);try EntityScopeProjection.register(RoutineDatabase(handle:db!),permit:entityScopeProjection);try SyncIncomingSourceErasure.register(RoutineDatabase(handle:db!),permit:incomingSourceErasure)}
        catch {sqlite3_close(db);db=nil;throw error}
        do {
            try nativeWriterAdmission.register(RoutineDatabase(handle:db!))
            if membershipFloorRecovery {
                guard !retirementRecovery,!membershipRecovery else {throw OSwindError.invalid("Select one restricted recovery operation")}
                let connection=RoutineDatabase(handle:db!)
                try connection.execute("PRAGMA synchronous=FULL; PRAGMA recursive_triggers=ON; PRAGMA secure_delete=ON; PRAGMA foreign_keys=ON; PRAGMA temp_store=\(temporaryPolicy.rawValue);")
                try nativeWriterAdmission.openMembershipFloorRecovery(connection,library:self,environment:nativeWriterEnvironment)
                try connection.execute("PRAGMA journal_mode=WAL")
                syncCaptureInstalled=true;return
            }
            if membershipRecovery {
                guard !retirementRecovery else {throw OSwindError.invalid("Select one restricted recovery operation")}
                let connection=RoutineDatabase(handle:db!)
                try connection.execute("PRAGMA synchronous=FULL; PRAGMA recursive_triggers=ON; PRAGMA secure_delete=ON; PRAGMA foreign_keys=ON; PRAGMA temp_store=\(temporaryPolicy.rawValue);")
                try nativeWriterAdmission.openMembershipRecovery(connection,library:self,environment:nativeWriterEnvironment)
                try connection.execute("PRAGMA journal_mode=WAL")
                syncCaptureInstalled=true;return
            }
            if retirementRecovery {
                let connection=RoutineDatabase(handle:db!)
                try connection.execute("PRAGMA synchronous=FULL; PRAGMA recursive_triggers=ON; PRAGMA secure_delete=ON; PRAGMA foreign_keys=ON; PRAGMA temp_store=\(temporaryPolicy.rawValue);")
                try nativeWriterAdmission.openRetirement(connection,library:self,environment:nativeWriterEnvironment)
                try connection.execute("PRAGMA journal_mode=WAL")
                syncCaptureInstalled=true;return
            }
            try nativeWriterAdmission.open(RoutineDatabase(handle:db!),library:self,environment:nativeWriterEnvironment)
        }catch {sqlite3_close(db);db=nil;throw error}
        do {
            try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA recursive_triggers=ON; PRAGMA secure_delete=ON; PRAGMA foreign_keys=ON; PRAGMA temp_store=\(temporaryPolicy.rawValue); PRAGMA temp.cache_size=-4096;")
            if version>=25 {try SyncChangeCapture.prepareWriterIfActive(RoutineDatabase(handle:db!))}
            try exec("BEGIN IMMEDIATE")
        } catch {sqlite3_close(db);db=nil;throw error}
        do {
        try exec("""
        CREATE TABLE IF NOT EXISTS memories (
            id TEXT PRIMARY KEY, timestamp REAL NOT NULL, kind TEXT NOT NULL, app TEXT NOT NULL,
            title TEXT NOT NULL, url TEXT, text TEXT NOT NULL, favorite INTEGER NOT NULL DEFAULT 0,
            payload BLOB NOT NULL, embedding BLOB, embedding_model TEXT
        );
        CREATE INDEX IF NOT EXISTS memories_time ON memories(timestamp DESC);
        CREATE INDEX IF NOT EXISTS memories_app_time ON memories(app, timestamp DESC);
        CREATE INDEX IF NOT EXISTS memories_kind_time ON memories(kind, timestamp DESC);
        CREATE INDEX IF NOT EXISTS memories_favorite_time ON memories(timestamp DESC) WHERE favorite=1;
        CREATE INDEX IF NOT EXISTS memories_embedding_model ON memories(embedding_model);
        CREATE VIRTUAL TABLE IF NOT EXISTS memory_fts USING fts5(id UNINDEXED, title, app, text, tokenize='unicode61 remove_diacritics 2');
        CREATE TRIGGER IF NOT EXISTS memory_insert AFTER INSERT ON memories BEGIN
            INSERT INTO memory_fts(id,title,app,text) VALUES(new.id,new.title,new.app,new.text);
        END;
        CREATE TRIGGER IF NOT EXISTS memory_delete AFTER DELETE ON memories BEGIN
            DELETE FROM memory_fts WHERE id=old.id;
        END;
        CREATE TRIGGER IF NOT EXISTS memory_update AFTER UPDATE ON memories BEGIN
            DELETE FROM memory_fts WHERE id=old.id;
            INSERT INTO memory_fts(id,title,app,text) VALUES(new.id,new.title,new.app,new.text);
        END;
        CREATE TABLE IF NOT EXISTS semantic_vectors (
            memory_id TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
            model TEXT NOT NULL, dimension INTEGER NOT NULL, vector BLOB NOT NULL,
            content_hash TEXT NOT NULL, PRIMARY KEY(memory_id,model)
        );
        CREATE INDEX IF NOT EXISTS semantic_model ON semantic_vectors(model);
        CREATE TRIGGER IF NOT EXISTS semantic_content_update AFTER UPDATE OF title,app,text,url ON memories
        WHEN old.title IS NOT new.title OR old.app IS NOT new.app OR old.text IS NOT new.text OR old.url IS NOT new.url
        BEGIN DELETE FROM semantic_vectors WHERE memory_id=new.id; END;
        CREATE TABLE IF NOT EXISTS chat_sessions (
            id TEXT PRIMARY KEY, title TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS chat_turns (
            id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES chat_sessions(id) ON DELETE CASCADE,
            timestamp REAL NOT NULL, payload BLOB NOT NULL
        );
        CREATE INDEX IF NOT EXISTS chat_session_time ON chat_turns(session_id,timestamp);
        \(CitationSchema.chat().replacingOccurrences(of:"CREATE TABLE ",with:"CREATE TABLE IF NOT EXISTS "));
        CREATE INDEX IF NOT EXISTS chat_source_memory ON chat_sources(memory_id);
        DROP TRIGGER IF EXISTS chat_source_erasure;
        CREATE TRIGGER chat_source_erasure BEFORE DELETE ON memories BEGIN
            UPDATE chat_sessions SET title='Conversation' WHERE id IN (SELECT t.session_id FROM chat_turns t JOIN chat_sources s ON s.turn_id=t.id WHERE s.memory_id=old.id);
            DELETE FROM chat_turns WHERE id IN (SELECT turn_id FROM chat_sources WHERE memory_id=old.id);
        END;
        DROP TRIGGER IF EXISTS chat_source_revision;
        CREATE TRIGGER chat_source_revision BEFORE UPDATE OF title,app,text,url,timestamp,kind ON memories
        WHEN old.title IS NOT new.title OR old.app IS NOT new.app OR old.text IS NOT new.text OR old.url IS NOT new.url OR old.timestamp IS NOT new.timestamp OR old.kind IS NOT new.kind
        BEGIN
            UPDATE chat_sessions SET title='Conversation' WHERE id IN (SELECT t.session_id FROM chat_turns t JOIN chat_sources s ON s.turn_id=t.id WHERE s.memory_id=old.id);
            DELETE FROM chat_turns WHERE id IN (SELECT turn_id FROM chat_sources WHERE memory_id=old.id);
        END;
        """)
        if version > 0 && version < 6 {
            let info = try prepare("SELECT 1 FROM pragma_table_info('chat_sources') WHERE name='passage_start'")
            let needsPassageColumns = sqlite3_step(info) != SQLITE_ROW; sqlite3_finalize(info)
            if needsPassageColumns { try exec("ALTER TABLE chat_sources ADD COLUMN passage_start INTEGER; ALTER TABLE chat_sources ADD COLUMN passage_length INTEGER;") }
        }
        if version >= 4 && version < 6 { try exec(VectorJournalSchema.migrateV5) }
        try exec(RoutineSchema.sql)
        try exec(HistoryErasureSchema.sql)
        try exec(RecapSchema.sql)
        try exec(VectorJournalSchema.sql)
        try exec(PassageSchema.sql)
        try exec(VectorStatisticsSchema.sql)
        if version < 6 { try exec(VectorStatisticsSchema.backfill) }
        if version < 4 { try exec(VectorJournalSchema.backfill) }
        try exec(StatisticsSchema.sql)
        try exec(SearchScopeSchema.sql)
        try exec(SpeakerSearchSchema.sql)
        try exec(SearchPreviewSchema.sql)
        try exec(VisualIndexSchema.sql)
        if version<19 {
            let sources=try prepare("SELECT payload FROM memories WHERE kind='screen'")
            defer {sqlite3_finalize(sources)}
            var code=sqlite3_step(sources)
            while code==SQLITE_ROW {try autoreleasepool {try replaceVisualProjection(decode(sources))};code=sqlite3_step(sources)}
            guard code==SQLITE_DONE else {throw failure()}
        }
        if version < 11 {
            let audio=try prepare("SELECT payload FROM memories WHERE kind='audio'")
            defer { sqlite3_finalize(audio) }
            var status=sqlite3_step(audio)
            while status==SQLITE_ROW {
                try autoreleasepool {let memory=try decode(audio);if version<10 {try replaceSpeakerProjection(memory)};try replaceSearchPreview(memory)}
                status=sqlite3_step(audio)
            }
            guard status==SQLITE_DONE else {throw failure()}
        }
        let statisticsState = try prepare("SELECT total=COALESCE((SELECT SUM(count) FROM application_statistics),0) FROM memory_statistics WHERE singleton=1")
        let statisticsNeedRepair = sqlite3_step(statisticsState) != SQLITE_ROW || sqlite3_column_int(statisticsState,0) != 1
        sqlite3_finalize(statisticsState)
        if version < 5 || statisticsNeedRepair { try exec(StatisticsSchema.backfill) }
        if version < 5 { try exec(StatisticsSchema.selectiveFTSUpdate) }
        try FullTextIdentitySchema.install(RoutineDatabase(handle:db!))
        try TagIndexSchema.install(RoutineDatabase(handle:db!))
        try RecordedMeetingSchema.install(RoutineDatabase(handle:db!))
        try RecordingAffiliationStore.install(RoutineDatabase(handle:db!))
        try RecordingSessionContinuity.install(RoutineDatabase(handle:db!))
        try RecordingSessionContinuity.checkAccounting(RoutineDatabase(handle:db!))
        try RecordingReassignmentStore.install(RoutineDatabase(handle:db!))
        try RecordingRelationshipIndexes.install(RoutineDatabase(handle:db!))
        try SyncIncomingEntitySchema.validateSourceTransition(RoutineDatabase(handle:db!),sourceVersion:version)
        try SyncIncomingSourceErasureSchema.validateSourceTransition(RoutineDatabase(handle:db!),sourceVersion:version)
        try exec(EntitySchema.sql)
        try exec(PIIScanSchema.sql)
        let pins=try prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='text_observation_pins'")
        let missingPins=sqlite3_step(pins) != SQLITE_ROW;sqlite3_finalize(pins)
        try exec("CREATE TABLE IF NOT EXISTS text_observation_pins(memory_id TEXT PRIMARY KEY REFERENCES memories(id) ON DELETE CASCADE) WITHOUT ROWID")
        try HistoricalEvidenceStore.install(RoutineDatabase(handle:db!),sourceVersion:version,repairMissingPins:missingPins)
        let upgradedCitations=try CitationSchema.migrate(RoutineDatabase(handle:db!),sourceVersion:version)
        try SyncVersionStore.migrateIncomingRunProtection(RoutineDatabase(handle:db!),sourceVersion:version)
        try SyncVersionStore.migrateIncomingSourceProtection(RoutineDatabase(handle:db!),sourceVersion:version)
        try SyncVersionStore.migrateEntityScopeProtection(RoutineDatabase(handle:db!),sourceVersion:version)
        if missingPins {try SyncVersionStore.repairMissingPinTriggers(RoutineDatabase(handle:db!))}
        if upgradedCitations {try HistoricalEvidenceStore.install(RoutineDatabase(handle:db!),sourceVersion:version,repairMissingPins:missingPins)}
        try HistoricalErasureSchema.install(RoutineDatabase(handle:db!),sourceVersion:version,repairMissingPins:missingPins)
        try TextObservationSchema.install(RoutineDatabase(handle:db!),sourceVersion:version,missingPins:missingPins) {
            try SyncChangeCapture.install(on:RoutineDatabase(handle:self.db!),sourceVersion:version,repairMissingPins:missingPins,repairCitationUpgrade:upgradedCitations)
        }
        if missingPins {try SyncCollectionHistory.repairMissingPinTriggers(RoutineDatabase(handle:db!))}
        try SyncIncomingSourceSchema.install(RoutineDatabase(handle:db!),sourceVersion:version,repairMissingPins:missingPins)
        try RoutineRunOriginalSchema.install(RoutineDatabase(handle:db!),sourceVersion:version,repairMissingPins:missingPins)
        try SyncIncomingEntitySchema.install(RoutineDatabase(handle:db!),sourceVersion:version,repairMissingPins:missingPins)
        try SyncOutgoingWorkQueue.migrateEntityOrdering(RoutineDatabase(handle:db!),sourceVersion:version)
        try SyncIncomingSourceErasureSchema.install(RoutineDatabase(handle:db!),sourceVersion:version,repairMissingPins:missingPins)
        try SyncIdentityCatalog.migrateLookupIndexIfPresent(RoutineDatabase(handle:db!))
        try EntityScopeSchema.install(RoutineDatabase(handle:db!),sourceVersion:version,repairMissingPins:missingPins)
        if version<22 {try exec(EntitySchema.migrateProjectRejections)}
        if version<15 {try rebuildRecapLinks()}
        try BackupErasureFence.install(RoutineDatabase(handle:db!))
        try erasureCancellable(RoutineDatabase(handle:db!)) {try NativeMediaSchema.install(RoutineDatabase(handle:db!),sourceVersion:version,observe:observeUpgrade)}
        let retainedVersion=try RoutineDatabase(handle:db!).eraseCount("PRAGMA user_version")
        try exec("PRAGMA user_version=\(max(Int(version),Self.schemaVersion,retainedVersion))")
        if version<Int32(Self.schemaVersion) {observeUpgrade?(.beforeCommit)}
        try Task.checkCancellation();try exec("COMMIT")
        } catch { try? exec("ROLLBACK"); sqlite3_close(db); db = nil; throw error }
        if version<Int32(Self.schemaVersion) {observeUpgrade?(.afterCommit)}
        syncCaptureInstalled=true
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        _ = finishRecapInvalidation()
    }
    public var isClosed:Bool {db==nil}
    /// Revalidate a prepared connection before attaching it to a visible model.
    /// This checks the current directory, not just its saved pathname.
    public func validateDirectoryIdentity() throws {try requireMediaRootIdentity()}
    /// Closes this connection only after supported retained/staging media work
    /// releases its reservations. Other readers may still prevent volume detach.
    public func close() throws {
        if isClosed {return}
        annCache.stopForClose()
        let activity:MediaAdmissionLease
        lock.lock();let retained=closeDirectory;lock.unlock()
        do {
            if let retained {activity=try retained.withRootDirectory {try MediaAdmissionLease.acquire(directory:$0,exclusive:true,expectedRoot:mediaRootIdentity)}}
            else {activity=try MediaAdmissionLease.acquire(root:root,exclusive:true,expectedRoot:mediaRootIdentity)}
        } catch {if isClosed {return};throw error}
        defer {activity.release()};lock.lock();defer {lock.unlock()}
        guard let handle=db else {return}
        metalScopeCache=nil;coverageCache.removeAll()
        guard sqlite3_close(handle)==SQLITE_OK else {throw OSwindError.unavailable("The library still has active database work. Wait for it to finish and retry closing.")}
        db=nil;closeDirectory=nil
    }
    deinit { annCache.cancel(); sqlite3_close(db) }
    func withRoutineDatabase<T>(_ body:(RoutineDatabase) throws -> T) throws -> T {
        lock.lock();defer {lock.unlock()}
        guard let db else {throw OSwindError.database("Library connection closed")}
        try nativeWriterAdmission.require(RoutineDatabase(handle:db),library:self)
        if syncCaptureInstalled {try SyncChangeCapture.prepareWriterIfActive(RoutineDatabase(handle:db))}
        return try body(RoutineDatabase(handle:db))
    }
    /// Short publication-only snapshot. No waiting for this connection, SQLite
    /// locks, credential refresh or a writer reservation. Existing authorizers
    /// stay installed; query_only additionally forbids callback writes.
    func withAvailableRoutineSnapshot<T>(_ body:(RoutineDatabase)throws->T)throws->T {
        guard lock.try() else {throw RecordedMeetingRefreshError.busy};defer {lock.unlock()}
        guard let db,sqlite3_get_autocommit(db) != 0 else {throw RecordedMeetingRefreshError.busy}
        let sql=RoutineDatabase(handle:db),timeout=try sql.eraseCount("PRAGMA busy_timeout"),queryOnly=try sql.eraseCount("PRAGMA query_only")
        sqlite3_busy_timeout(db,0);defer {sqlite3_busy_timeout(db,Int32(timeout))}
        try sql.execute("PRAGMA query_only=ON");defer {try? sql.execute("PRAGMA query_only=\(queryOnly)")}
        try sql.execute("SAVEPOINT prepared_publication")
        do {
            try nativeWriterAdmission.requirePreparedRead(sql)
            let result=try body(sql);try sql.execute("RELEASE prepared_publication");return result
        }catch {try? sql.execute("ROLLBACK TO prepared_publication");try? sql.execute("RELEASE prepared_publication");throw error}
    }
    /// Caller holds media before entering this SQL scope. Normal writes remain
    /// denied by SQL capabilities; only the typed cleanup scope grants them.
    func withRetirementDatabase<T>(_ body:(RoutineDatabase)throws->T)throws->T {
        lock.lock();defer {lock.unlock()}
        guard nativeWriterAdmission.retirementQuarantined,let db else {throw OSwindError.unavailable("Use the current quarantined retirement library")}
        return try nativeWriterAdmission.withDeliveryMutation {try body(RoutineDatabase(handle:db))}
    }
    /// Existing-only saved membership recovery. No ordinary admission escapes
    /// this scope; SQL writes additionally require the typed owner capability.
    func withMembershipDatabase<T>(_ body:(RoutineDatabase)throws->T)throws->T {
        lock.lock();defer {lock.unlock()}
        guard nativeWriterAdmission.membershipQuarantined,let db else {throw OSwindError.unavailable("Use the quarantined saved membership operation")}
        return try nativeWriterAdmission.withDeliveryMutation {try body(RoutineDatabase(handle:db))}
    }
    func withMembershipFloorDatabase<T>(_ body:(RoutineDatabase)throws->T)throws->T {
        lock.lock();defer {lock.unlock()}
        guard nativeWriterAdmission.membershipFloorQuarantined,let db else {throw OSwindError.unavailable("Use the quarantined saved membership floor upgrade")}
        return try nativeWriterAdmission.withDeliveryMutation {try body(RoutineDatabase(handle:db))}
    }
    private func exec(_ sql: String) throws {guard let db else {throw OSwindError.unavailable("The library connection is closed")};try nativeWriterAdmission.require(RoutineDatabase(handle:db),library:self);if syncCaptureInstalled {try SyncChangeCapture.prepareWriterIfActive(RoutineDatabase(handle:db))};if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK { throw failure() } }
    private func failure() -> OSwindError {guard db != nil else {return .unavailable("The library connection is closed")};return .database(String(cString: sqlite3_errmsg(db))) }
    private func prepare(_ sql: String) throws -> OpaquePointer {guard let db else {throw OSwindError.unavailable("The library connection is closed")};try nativeWriterAdmission.require(RoutineDatabase(handle:db),library:self);var stmt: OpaquePointer?; guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure() }; do {if syncCaptureInstalled,sqlite3_stmt_readonly(stmt)==0 {try SyncChangeCapture.prepareWriterIfActive(RoutineDatabase(handle:db))}}catch {sqlite3_finalize(stmt);throw error};return stmt }
    private func bind(_ stmt: OpaquePointer, _ index: Int32, _ value: String?) { if let value { sqlite3_bind_text64(stmt,index,value,UInt64(value.utf8.count),transient,UInt8(SQLITE_UTF8)) } else { sqlite3_bind_null(stmt, index) } }
    private func string(_ stmt: OpaquePointer, _ column: Int32) -> String { guard let text = sqlite3_column_text(stmt,column) else { return "" }; return String(decoding:UnsafeBufferPointer(start:text,count:Int(sqlite3_column_bytes(stmt,column))),as:UTF8.self) }
    private func decode(_ stmt: OpaquePointer, column: Int32 = 0) throws -> Memory {
        guard let bytes = sqlite3_column_blob(stmt, column) else { throw OSwindError.database("Missing payload") }
        let memory=try JSONDecoder().decode(Memory.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, column))))
        try memory.validateRecordingDetails();return memory
    }
    public func insert(_ memory:Memory) throws {try insertValidated(memory,deferRecapLinks:false)}
    func insertRestoringRecap(_ memory:Memory) throws {try insertValidated(memory,deferRecapLinks:true)}
    private func insertValidated(_ memory:Memory,deferRecapLinks:Bool) throws {
        lock.lock(); defer { lock.unlock() }
        guard deferRecapLinks || memory.recap?.sources.allSatisfy({$0.historicalHandle==nil}) != false else {throw OSwindError.invalid("Historical recap bindings require the trusted incoming or backup adapter")}
        guard memory.originalEvidence==nil else {throw OSwindError.invalid("Original evidence is read-only. Save an independent note to create a new source.")}
        guard memory.searchPreview==nil else { throw OSwindError.invalid("Hydrate a search preview before saving a source") }
        try memory.validateRecordingDetails()
        try memory.textObservation?.validated(for:memory)
        guard !memory.id.isEmpty, memory.id.count < 200, memory.text.count <= 1_000_000 else { throw OSwindError.invalid("Invalid memory size or identifier") }
        if let transcript=memory.transcript { _ = try transcript.validated(); guard memory.kind == .audio,memory.text == transcript.text else { throw OSwindError.invalid("Transcript and source text differ") } }
        if let visual=memory.visualRecording {_ = try visual.validated();guard memory.kind == .screen,memory.text==visual.text else {throw OSwindError.invalid("Visual recording and source text differ")}}
        guard memory.videoPath==nil || memory.visualRecording != nil else {throw OSwindError.invalid("A replay asset requires frame metadata")}
        guard memory.audioSessionID.map({!$0.isEmpty && $0.count<=200}) ?? true else { throw OSwindError.invalid("Invalid audio session identifier") }
        for path in [memory.imagePath, memory.audioPath,memory.videoPath].compactMap({$0}) { guard assetURL(path) != nil else { throw OSwindError.invalid("Asset path must stay inside the memory store") } }
        // Reserve the writer before reading old evidence. A deferred read then
        // write can fail immediately with SQLITE_BUSY across store connections.
        guard db != nil else {throw OSwindError.unavailable("The library connection is closed")}
        let ownsTransaction=sqlite3_get_autocommit(db) != 0
        try exec(ownsTransaction ? "BEGIN IMMEDIATE":"SAVEPOINT memory_insert")
        do {
        try validateRecapInsertion(memory,deferred:deferRecapLinks)
        let previous=try get(memory.id)
        if let before=previous,before.kind == .recordingMetadata,memory.kind == .recordingMetadata,
           let a=before.recordingDetails?.scope,let b=memory.recordingDetails?.scope,RecordingDetails.sameTarget(a,b) {
            try RecordingAffiliationStore.rememberProjection(RoutineDatabase(handle:db!),memory:before)
        }
        if let before=previous,try !incomingSourceProjection.permits(memory) {
            let changed=before.timestamp.timeIntervalSince1970.bitPattern != memory.timestamp.timeIntervalSince1970.bitPattern || before.kind != memory.kind || [before.title,before.app,before.text].map({Data($0.utf8)}) != [memory.title,memory.app,memory.text].map({Data($0.utf8)}) || before.url.map({Data($0.utf8)}) != memory.url.map({Data($0.utf8)})
            if changed {try retireEntityScopesForSourceRevision(memory.id,db:RoutineDatabase(handle:db!))}
        }
        if let before=previous,before.textObservation != nil || memory.textObservation != nil,before.evidenceHash != memory.evidenceHash,try !incomingSourceProjection.permits(memory) {
            let unpin=try prepare("DELETE FROM text_observation_pins WHERE memory_id=?");defer {sqlite3_finalize(unpin)};bind(unpin,1,memory.id)
            guard sqlite3_step(unpin)==SQLITE_DONE else {throw failure()}
        }
        if memory.kind == .audio || memory.kind == .screen,let current=previous,current.transcript != memory.transcript || current.visualRecording != memory.visualRecording,try !incomingSourceProjection.permits(memory) { try invalidateAudioEvidence(memory.id) }
        let stmt = try prepare("INSERT INTO memories(id,timestamp,kind,app,title,url,text,favorite,payload,embedding,embedding_model) VALUES(?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET timestamp=excluded.timestamp,kind=excluded.kind,app=excluded.app,title=excluded.title,url=excluded.url,text=excluded.text,favorite=excluded.favorite,payload=excluded.payload,embedding=excluded.embedding,embedding_model=excluded.embedding_model")
        defer { sqlite3_finalize(stmt) }
        var payload = memory; payload.embedding = nil
        let data = try JSONEncoder().encode(payload)
        guard data.count <= Self.maximumRecordBytes else { throw OSwindError.invalid("Memory payload exceeds 128 MiB") }
        guard memory.textObservation==nil || data.count<=262144 else {throw OSwindError.invalid("Sampled text payload exceeds 256 KiB")}
        bind(stmt, 1, memory.id); sqlite3_bind_double(stmt, 2, memory.timestamp.timeIntervalSince1970); bind(stmt, 3, memory.kind.rawValue); bind(stmt, 4, memory.app); bind(stmt, 5, memory.title); bind(stmt, 6, memory.url); bind(stmt, 7, memory.text); sqlite3_bind_int(stmt, 8, memory.favorite ? 1 : 0)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 9, $0.baseAddress, Int32(data.count), transient) }
        if let vector = memory.embedding, !vector.isEmpty, vector.allSatisfy({$0.isFinite}) { _ = vector.withUnsafeBytes { sqlite3_bind_blob(stmt, 10, $0.baseAddress, Int32($0.count), transient) } }
        bind(stmt, 11, memory.embeddingModel)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure() }
        try replaceSpeakerProjection(memory);try replaceSearchPreview(memory);try replaceVisualProjection(memory);try replaceRecapLinks(memory,deferred:deferRecapLinks)
        if let previous,try !incomingSourceProjection.permits(memory) {
            try RecordingReassignmentStore.rememberNativeChange(RoutineDatabase(handle:db!),before:previous,after:memory)
        }
        try Task.checkCancellation();try exec(ownsTransaction ? "COMMIT":"RELEASE memory_insert")
        if ownsTransaction {_ = finishRecapInvalidation()}
        } catch { try? exec(ownsTransaction ? "ROLLBACK":"ROLLBACK TO memory_insert; RELEASE memory_insert"); throw error }
    }
    private func replaceSearchPreview(_ memory:Memory) throws {
        guard memory.searchPreview==nil,memory.originalEvidence==nil else { throw OSwindError.invalid("Cannot cache an incomplete source") }
        guard memory.kind == .audio,let transcript=memory.transcript else {
            let remove=try prepare("DELETE FROM audio_search_previews WHERE memory_id=?");defer {sqlite3_finalize(remove)};bind(remove,1,memory.id)
            guard sqlite3_step(remove)==SQLITE_DONE else {throw failure()};return
        }
        var preview=memory;preview.transcript=nil;preview.embedding=nil
        preview.searchPreview=MemorySearchPreview(memory:memory,transcript:transcript)
        let data=try JSONEncoder().encode(preview)
        let stmt=try prepare("INSERT INTO audio_search_previews(memory_id,payload) VALUES(?,?) ON CONFLICT(memory_id) DO UPDATE SET payload=excluded.payload")
        defer {sqlite3_finalize(stmt)};bind(stmt,1,memory.id)
        _ = data.withUnsafeBytes {sqlite3_bind_blob(stmt,2,$0.baseAddress,Int32(data.count),transient)}
        guard sqlite3_step(stmt)==SQLITE_DONE else {throw failure()}
    }
    private func getForSearch(_ id:String,detail:SearchDetail) throws -> Memory? {
        if detail == .full {return try get(id)}
        let stmt=try prepare("SELECT COALESCE(p.payload,m.payload) FROM memories m LEFT JOIN audio_search_previews p ON p.memory_id=m.id WHERE m.id=?")
        defer {sqlite3_finalize(stmt)};bind(stmt,1,id)
        return sqlite3_step(stmt)==SQLITE_ROW ? try decode(stmt):nil
    }
    /// Revalidate and load complete evidence in one read snapshot. Deleted or
    /// revised sources fail explicitly, rather than silently retargeting offsets.
    public func hydrate(_ hits:[SearchHit],pinTextObservations:Bool=false) throws -> [SearchHit] {
        let pins=pinTextObservations && hits.contains {$0.memory.textObservation != nil && $0.memory.originalEvidence==nil}
        let activity=try (pins || hits.contains(where:{$0.visual != nil || $0.memory.originalEvidence != nil})) ? mediaWriteLease():nil
        defer {activity?.release()}
        lock.lock();defer {lock.unlock()};try Task.checkCancellation()
        let owns=pins && db.map {sqlite3_get_autocommit($0) != 0} == true
        try exec(owns ? "BEGIN IMMEDIATE":"SAVEPOINT hydrate_sources")
        do {let result=try hits.map { hit in
            try Task.checkCancellation()
            let expected=hit.memory.searchPreview?.sourceRevision ?? hit.memory.evidenceHash
            if let original=hit.memory.originalEvidence {
                guard hit.visual==nil,hit.memory.id=="original-"+original.handle else {throw OSwindError.invalid("Historical evidence locator differs")}
                let current=try withRoutineDatabase {try historicalEvidence($0,original.handle).memory}
                guard current.originalEvidence==original,current.evidenceHash==expected,hit.passage.map({$0.text(in:current.text) != nil}) ?? true else {throw OSwindError.unavailable("The exact historical evidence changed or was erased")}
                return SearchHit(memory:current,score:hit.score,match:hit.match,passage:hit.passage,visual:nil)
            }
            guard let current=try get(hit.id),current.searchPreview==nil,current.originalEvidence==nil,hit.memory.originalEvidence==nil else {throw OSwindError.unavailable("This source changed or was removed. Refresh the results and open it again.")}
            let exact=current.evidenceHash==expected
            let appended = pinTextObservations && !exact ? try current.extendsTextObservation(hit.memory):false
            guard exact || appended else {throw OSwindError.unavailable("This source changed or was removed. Refresh the results and open it again.")}
            guard hit.passage.map({$0.text(in:current.text) != nil}) ?? true else {throw OSwindError.invalid("The source passage is no longer valid")}
            if let visual=hit.visual {try validateVisualMatch(visual,memory:current)}
            if pins {try withRoutineDatabase {try $0.pinTextObservation(current)}}
            return SearchHit(memory:current,score:hit.score,match:hit.match,passage:hit.passage,visual:hit.visual)
        };try Task.checkCancellation();try exec(owns ? "COMMIT":"RELEASE hydrate_sources");return result
        } catch {try? exec(owns ? "ROLLBACK":"ROLLBACK TO hydrate_sources; RELEASE hydrate_sources");throw error}
    }
    public func hydrate(_ memory:Memory) throws -> Memory {try hydrate([SearchHit(memory:memory,score:0,match:"")])[0].memory}
    private func replaceSpeakerProjection(_ memory:Memory) throws {
        let labels=memory.kind == .audio ? Set(memory.transcript?.segments.compactMap(\.speaker) ?? []):[]
        let existing=try prepare("SELECT label FROM audio_speakers WHERE memory_id=?"); defer { sqlite3_finalize(existing) }; bind(existing,1,memory.id)
        var old=Set<String>(); while sqlite3_step(existing)==SQLITE_ROW { old.insert(string(existing,0)) }
        guard old != labels else { return }
        let remove=try prepare("DELETE FROM audio_speakers WHERE memory_id=?"); defer { sqlite3_finalize(remove) }; bind(remove,1,memory.id)
        guard sqlite3_step(remove)==SQLITE_DONE else { throw failure() }
        let add=try prepare("INSERT INTO audio_speakers(memory_id,label,label_key) VALUES(?,?,?)"); defer { sqlite3_finalize(add) }
        for label in labels.sorted() {
            sqlite3_reset(add); sqlite3_clear_bindings(add); bind(add,1,memory.id); bind(add,2,label); bind(add,3,SpeakerLabel.key(label))
            guard sqlite3_step(add)==SQLITE_DONE else { throw failure() }
        }
    }
    private func invalidateAudioEvidence(_ id:String) throws {
        try invalidateRecapDependents(id)
        let title=try prepare("UPDATE chat_sessions SET title='Conversation' WHERE id IN (SELECT t.session_id FROM chat_turns t JOIN chat_sources s ON s.turn_id=t.id WHERE s.memory_id=?)"); defer { sqlite3_finalize(title) }; bind(title,1,id)
        guard sqlite3_step(title)==SQLITE_DONE else { throw failure() }
        let turns=try prepare("DELETE FROM chat_turns WHERE id IN (SELECT turn_id FROM chat_sources WHERE memory_id=?)"); defer { sqlite3_finalize(turns) }; bind(turns,1,id)
        guard sqlite3_step(turns)==SQLITE_DONE else { throw failure() }
    }
    public func assetURL(_ relative: String) -> URL? {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2, ["images", "audio","video"].contains(String(parts[0])), !relative.hasPrefix("/"), !parts.contains(".."), !parts.contains("") else { return nil }
        var walking = root
        for part in parts {
            walking.appendPathComponent(String(part))
            if let attrs = try? FileManager.default.attributesOfItem(atPath: walking.path), attrs[.type] as? FileAttributeType == .typeSymbolicLink { return nil }
        }
        let candidate = root.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
        guard candidate.path.hasPrefix(root.standardizedFileURL.resolvingSymlinksInPath().path + "/") else { return nil }
        return candidate
    }
    public func get(_ id: String) throws -> Memory? {
        lock.lock(); defer { lock.unlock() }; let stmt = try prepare("SELECT payload FROM memories WHERE id=?"); defer { sqlite3_finalize(stmt) }; bind(stmt, 1, id); return sqlite3_step(stmt) == SQLITE_ROW ? try decode(stmt) : nil
    }
    func conditions(_ filter: SearchFilter, prefix: String = "m.", expression: SearchExpressionPlan? = nil,includeTextObservations:Bool=true,rowLocalExpressions:Bool=false) -> (String, [String]) {
        if filter.unavailableEntityScope != nil || filter.recordingScope?.selector == .unavailable {return ("0=1",[])}
        // An inverted interval can otherwise match a span crossing both bounds.
        // Public query resolution reports the error; raw store APIs fail closed.
        if filter.start?.timeIntervalSince1970.isFinite == false || filter.end?.timeIntervalSince1970.isFinite == false {return ("0=1",[])}
        if let start=filter.start,let end=filter.end,start>=end {return ("0=1",[])}
        var parts = ["1=1"]; var values = [String]()
        if let app = filter.app, !app.isEmpty { parts.append("\(prefix)app=?"); values.append(app) }
        if let kind = filter.kind { parts.append("\(prefix)kind=?"); values.append(kind.rawValue) }
        if let start = filter.start {
            let value=String(start.timeIntervalSince1970)
            if includeTextObservations && filter.sourceStartsOnly != true {
                // Valid spans never exceed 15 minutes. Bound the timestamp
                // index first, then inspect only older candidate IDs. CASE
                // avoids SQLite's million-row MULTI-INDEX OR + sort plan.
                let lower=String(start.addingTimeInterval(-TextObservationSpan.maximumDuration-1).timeIntervalSince1970)
                parts.append("(\(prefix)timestamp>=? AND CASE WHEN \(prefix)timestamp>=? THEN 1 ELSE EXISTS(SELECT 1 FROM text_observation_ranges _observed WHERE _observed.memory_id=\(prefix)id AND _observed.last_observed>=?) END)");values += [lower,value,value]
            }
            else {parts.append("\(prefix)timestamp>=?");values.append(value)}
        }
        if let end = filter.end { parts.append("\(prefix)timestamp<?"); values.append(String(end.timeIntervalSince1970)) }
        if filter.favoritesOnly { parts.append("\(prefix)favorite=1") }
        if let tag = filter.tag { parts.append("EXISTS (SELECT 1 FROM memory_tags t WHERE t.memory_id=\(prefix)id AND t.tag=?)"); values.append(tag) }
        if let entity=filter.entityID { parts.append("EXISTS (SELECT 1 FROM entity_mentions e WHERE e.memory_id=\(prefix)id AND e.entity_id=?)"); values.append(entity) }
        if let recording=filter.recordingScope {
            parts.append("\(prefix)kind='audio'")
            if recording.selector == .session {
                parts.append("(SELECT value FROM store_metadata WHERE key='recorded_meeting_index_version')=? AND EXISTS(SELECT 1 FROM recorded_meeting_sources _recording WHERE _recording.memory_id=\(prefix)id AND _recording.grouped=1 AND _recording.recording_id=?)");values += [RecordedMeetingSchema.currentVersion,recording.id!]
            }else {parts.append("\(prefix)id=? AND oswind_recording_evidence_v1(\(prefix)payload)=?");values += [recording.id!,recording.revision!]}
        }
        if let speaker=filter.speaker { parts.append("EXISTS (SELECT 1 FROM audio_speakers s WHERE s.memory_id=\(prefix)id AND s.label_key=?)"); values.append(SpeakerLabel.key(speaker)) }
        if let constraint = expression?.constraint {
            if expression?.materialized == true { parts.append("\(prefix)id IN (SELECT id FROM temp.search_expression_scope)") }
            else if rowLocalExpressions {parts.append(constraint.candidatePredicate(prefix:prefix,values:&values))}
            else { parts.append(constraint.predicate(prefix:prefix,values:&values)) }
        }
        return (parts.joined(separator: " AND "), values)
    }
    /// FTS operands can match many rows. Re-running their IN subqueries for
    /// every native candidate made a 20k Metal query take seconds. Keep a private
    /// disk-backed ID set for this one SQLite snapshot, then use indexed lookups.
    private func materializeExpression(_ input: SearchExpressionPlan) throws -> SearchExpressionPlan {
        guard let constraint = input.constraint,!input.materialized else { return input }
        try Task.checkCancellation()
        sqlite3_progress_handler(db,1000,{ _ in Task.isCancelled ? 1:0 },nil)
        defer { sqlite3_progress_handler(db,0,nil,nil) }
        do {
            try exec("CREATE TEMP TABLE IF NOT EXISTS search_expression_scope(id TEXT PRIMARY KEY) WITHOUT ROWID; DELETE FROM temp.search_expression_scope; PRAGMA temp.cache_size=-4096;")
            var values = [String](); let predicate = constraint.predicate(prefix:"m.",values:&values)
            let statement = try prepare("INSERT INTO temp.search_expression_scope SELECT m.id FROM memories m WHERE "+predicate); defer { sqlite3_finalize(statement) }
            for (offset,value) in values.enumerated() { bind(statement,Int32(offset+1),value) }
            guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
        } catch { if Task.isCancelled { throw CancellationError() }; throw error }
        var result = input; result.materialized = true; return result
    }
    /// Cheap indexed necessary conditions avoid ranking the whole FTS corpus
    /// for a metadata scope that cannot contain a source. These are not cached
    /// and do not replace the complete combined predicate before LIMIT.
    private func searchMetadataCanMatch(_ filter:SearchFilter)throws->Bool {
        var probes=[(String,[String])]()
        if let app=filter.app,!app.isEmpty {probes.append(("SELECT 1 FROM memories WHERE app=? LIMIT 1",[app]))}
        if let kind=filter.kind {probes.append(("SELECT 1 FROM memories WHERE kind=? LIMIT 1",[kind.rawValue]))}
        if filter.favoritesOnly {probes.append(("SELECT 1 FROM memories WHERE favorite=1 LIMIT 1",[]))}
        if let tag=filter.tag {probes.append(("SELECT 1 FROM memory_tags WHERE tag=? LIMIT 1",[tag]))}
        if let entity=filter.entityID {probes.append(("SELECT 1 FROM entity_mentions WHERE entity_id=? LIMIT 1",[entity]))}
        if let speaker=filter.speaker {probes.append(("SELECT 1 FROM audio_speakers WHERE label_key=? LIMIT 1",[SpeakerLabel.key(speaker)]))}
        if filter.start != nil || filter.end != nil {
            let time=SearchFilter(start:filter.start,end:filter.end,sourceStartsOnly:filter.sourceStartsOnly)
            let (predicate,values)=conditions(time)
            probes.append(("SELECT 1 FROM memories m WHERE "+predicate+" LIMIT 1",values))
        }
        for (sql,values) in probes {
            let row=try prepare(sql);defer {sqlite3_finalize(row)}
            for (index,value) in values.enumerated() {bind(row,Int32(index+1),value)}
            let status=sqlite3_step(row);if status==SQLITE_DONE {return false};guard status==SQLITE_ROW else {throw failure()}
        }
        return true
    }
    /// An absent required operand otherwise forces every ranked candidate
    /// through the row-local expression. Probe both content and speaker FTS in
    /// this same snapshot; never cache the result across writes/searches.
    private func searchExpressionCanMatch(_ expression:SearchExpressionPlan)throws->Bool {
        guard let constraint=expression.constraint else {return true}
        var observed=[SearchExpressionPlan.Atom:Bool]()
        return try constraint.mayMatchAnySource {atom in
            try Task.checkCancellation()
            if let result=observed[atom] {return result}
            let row=try prepare("SELECT EXISTS(SELECT 1 FROM memory_fts WHERE memory_fts MATCH ?) OR EXISTS(SELECT 1 FROM speaker_fts WHERE speaker_fts MATCH ?)")
            defer {sqlite3_finalize(row)}
            bind(row,1,atom.fts);bind(row,2,atom.fts)
            guard sqlite3_step(row)==SQLITE_ROW else {throw failure()}
            let result=sqlite3_column_int(row,0) != 0;observed[atom]=result;return result
        }
    }
    /// Inspect the actual source/vector tables inside the search snapshot. A
    /// caller's coverage hint may predate another connection's committed work.
    private func hasSearchVectors(_ model:String)throws->Bool {
        let row=try prepare("SELECT EXISTS(SELECT 1 FROM memories WHERE embedding_model=? AND embedding IS NOT NULL) OR EXISTS(SELECT 1 FROM semantic_vectors WHERE model=?) OR EXISTS(SELECT 1 FROM semantic_passages WHERE model=?)");defer {sqlite3_finalize(row)}
        for index:Int32 in 1...3 {bind(row,index,model)}
        guard sqlite3_step(row)==SQLITE_ROW else {throw failure()};return sqlite3_column_int(row,0) != 0
    }
    public static func queryTerms(_ input: String) -> [String] {
        let stopwords: Set<String> = ["a","an","the","and","or","is","are","was","were","be","been","being","to","of","for","in","on","at","by","from","with","as","it","its","s","t","do","does","did","can","could","would","should","will","we","our","i","my","me","you","your","they","their","this","that","these","those","what","which","who","when","where","how","why","about","before","after","la","le","les","el","los","las","de","del","du","des","un","une","en","et","y","que","qui","comment","por","para"]
        let all = input.lowercased().split(whereSeparator:{ !$0.isLetter && !$0.isNumber }).map(String.init)
        let content = all.filter { !stopwords.contains($0) }
        return Array((content.isEmpty ? all : content).prefix(24))
    }
    public static func ftsQuery(_ input: String) -> String { queryTerms(input).map { "\"\($0)\"*" }.joined(separator:" OR ") }
    private static func keywordBonus(query: String, memory: Memory, rank: Int) -> Double {
        let terms = queryTerms(query); guard !terms.isEmpty else { return 0 }
        let words = memory.searchableText.lowercased().split(whereSeparator:{ !$0.isLetter && !$0.isNumber })
        let coverage = Double(terms.filter { term in words.contains { $0.hasPrefix(term) } }.count)/Double(terms.count)
        // A bounded lexical bonus breaks close semantic ties without letting a
        // single matching question word overwhelm a cross-language match.
        return 0.08 * coverage / (1 + Double(rank)*0.1)
    }
    public func search(_ filter: SearchFilter, mode: SearchMode = .hybrid, vector: [Float]? = nil, modelID: String? = nil, minimumSimilarity: Double = 0.15, similarityFusion: Bool = false, indexPolicy: SearchIndexPolicy = .exact, indexedCount: Int? = nil, allowIndexOnLowPower: Bool = false, detail:SearchDetail = .full, expression:SearchExpressionPlan? = nil, execution: ((SearchExecution) -> Void)? = nil) throws -> [SearchHit] {
        try filter.requireAvailableEntityScope();try prepareRecordingScope(filter.recordingScope)
        guard mode != .visual else {throw OSwindError.invalid("Use the visual retrieval engine for appearance search")}
        try Task.checkCancellation()
        var queryPlan = try expression ?? SearchExpressionPlan.make(filter.query)
        var indexStatus: SearchIndexStatus?
        let scoped = conditions(filter,expression:queryPlan).0 != "1=1"
        // Current measured native predicate callbacks cost more than a scoped
        // exact scan. Keep Automatic conservative until scoped indexing improves.
        if mode != .keyword, !queryPlan.keywordFTS.isEmpty, let vector, let modelID, indexPolicy != .exact, indexPolicy == .indexed || !scoped {
            let count = try vectorEntityCount(modelID:modelID)
            if indexPolicy == .indexed || count >= 20_000 { indexStatus = annCache.prepare(modelID:modelID,dimensions:vector.count,count:count,allowLowPower:allowIndexOnLowPower) }
        }
        lock.lock(); defer { lock.unlock() }
        do {
        try exec("SAVEPOINT search_snapshot"); defer {
            sqlite3_progress_handler(db,0,nil,nil)
            if queryPlan.materialized { try? exec("DELETE FROM temp.search_expression_scope") }
            try? exec("RELEASE search_snapshot")
        }
        sqlite3_progress_handler(db,1000,{_ in Task.isCancelled ? 1:0},nil)
        guard try searchMetadataCanMatch(filter),try searchExpressionCanMatch(queryPlan) else {try Task.checkCancellation();execution?(SearchExecution(strategy:"exact",warnings:[]));return []}
        var strategy = "exact", diagnostics = [String]()
        let limit = min(500, max(1, filter.limit)); let (whereSQL, values) = conditions(filter,expression:queryPlan,rowLocalExpressions:true)
        let query = queryPlan.keywordFTS
        let payload=detail == .preview ? "COALESCE(preview.payload,m.payload)":"m.payload"
        let previewJoin=detail == .preview ? " LEFT JOIN audio_search_previews preview ON preview.memory_id=m.id":""
        var keyword = [Memory](); var scored = [String: SearchHit]()
        if query.isEmpty || mode != .semantic {
            let sql = query.isEmpty ? "SELECT \(payload) FROM memories m\(previewJoin) WHERE \(whereSQL) ORDER BY m.timestamp DESC LIMIT ?" : "SELECT \(payload) FROM memory_fts f JOIN memories m ON m.id=f.id\(previewJoin) WHERE memory_fts MATCH ? AND f.rank MATCH 'bm25(0,3,1,1)' AND \(whereSQL) ORDER BY f.rank LIMIT ?"
            let stmt = try prepare(sql); defer { sqlite3_finalize(stmt) }; var index: Int32 = 1
            if !query.isEmpty { bind(stmt, index, query); index += 1 }
            for value in values { bind(stmt, index, value); index += 1 }; sqlite3_bind_int(stmt, index, Int32(query.isEmpty || mode == .keyword ? limit : max(limit, 100)))
            var keywordStatus = sqlite3_step(stmt)
            while keywordStatus == SQLITE_ROW { try Task.checkCancellation(); keyword.append(try decode(stmt)); keywordStatus = sqlite3_step(stmt) }
            guard keywordStatus == SQLITE_DONE else { throw failure() }
            for (rank, memory) in keyword.enumerated() { scored[memory.id] = SearchHit(memory: memory, score: query.isEmpty ? memory.timestamp.timeIntervalSince1970 : (similarityFusion && mode == .hybrid ? Self.keywordBonus(query:filter.query,memory:memory,rank:rank) : 1 / Double(60 + rank)), match: query.isEmpty ? "recent" : "keyword") }
            if !query.isEmpty {
                let names=try prepare("SELECT m.id FROM speaker_fts f JOIN memories m ON m.id=f.memory_id WHERE speaker_fts MATCH ? AND \(whereSQL) GROUP BY m.id ORDER BY m.timestamp DESC,m.id LIMIT ?")
                defer { sqlite3_finalize(names) }; bind(names,1,queryPlan.speakerFTS)
                for (offset,value) in values.enumerated() { bind(names,Int32(offset+2),value) }; sqlite3_bind_int(names,Int32(values.count+2),Int32(max(limit,100)))
                var rank=0
                var speakerStatus = sqlite3_step(names)
                while speakerStatus == SQLITE_ROW {
                    try Task.checkCancellation()
                    let id=string(names,0)
                    let score=similarityFusion && mode == .hybrid ? 0.08/(1+Double(rank)*0.1):1/Double(60+rank)
                    if var hit=scored[id] { hit.score += score*0.25; hit.match="keyword + speaker"; scored[id]=hit }
                    else if let memory=try getForSearch(id,detail:detail) { scored[id]=SearchHit(memory:memory,score:score,match:"speaker name") }
                    rank += 1; speakerStatus = sqlite3_step(names)
                }
                guard speakerStatus == SQLITE_DONE else { throw failure() }
            }
        }
        if !query.isEmpty, mode != .keyword, let vector, let modelID, let scorer = CosineScorer(vector), try hasSearchVectors(modelID) {
            // Native masks and full vector scans benefit from one indexed set.
            // Delay that work until there is a real semantic stage; keyword and
            // vectorless fallback searches only inspect their ranked candidates.
            queryPlan = try materializeExpression(queryPlan)
            sqlite3_progress_handler(db,1000,{_ in Task.isCancelled ? 1:0},nil)
            let (whereSQL,values)=conditions(filter,expression:queryPlan)
            var indexed: [SemanticCandidate]?
            var candidateStrategy = "ann-exact-rerank"
            if indexStatus != nil {
                do { indexed = try indexedCandidates(filter,modelID:modelID,dimensions:vector.count,scorer:scorer,minimumSimilarity:minimumSimilarity,limit:max(limit,100),expression:queryPlan,strategy:{ candidateStrategy = $0 }) }
                catch { diagnostics.append("Fast index unavailable; exact search used. "+error.localizedDescription) }
                if indexed == nil && diagnostics.isEmpty {
                    diagnostics.append(indexStatus!.state == "ready" ? "Fast index is catching up; exact search used." : indexStatus!.message + " · exact search used.")
                }
            }
            let best: [SemanticCandidate]
            if let indexed { best = indexed; strategy = candidateStrategy }
            else {
            let vectorJoin = whereSQL == "1=1" ? "semantic_vectors v JOIN memories m ON m.id=v.memory_id" : "memories m CROSS JOIN semantic_vectors v ON m.id=v.memory_id"
            let stmt = try prepare("SELECT m.id,m.embedding,m.timestamp,-1,0 FROM memories m WHERE \(whereSQL) AND embedding IS NOT NULL AND embedding_model=? AND NOT EXISTS (SELECT 1 FROM semantic_vectors v WHERE v.memory_id=m.id AND v.model=m.embedding_model) UNION ALL SELECT m.id,v.vector,m.timestamp,-1,0 FROM \(vectorJoin) WHERE \(whereSQL) AND v.model=? UNION ALL SELECT m.id,p.vector,m.timestamp,p.start,p.length FROM semantic_passages p JOIN memories m ON m.id=p.memory_id WHERE \(whereSQL) AND p.model=?")
            defer { sqlite3_finalize(stmt) }; for (i,v) in values.enumerated() { bind(stmt, Int32(i+1), v) }; bind(stmt, Int32(values.count + 1), modelID)
            for (i,v) in values.enumerated() { bind(stmt,Int32(values.count+2+i),v) }; bind(stmt,Int32(2*values.count+2),modelID)
            for (i,v) in values.enumerated() { bind(stmt,Int32(2*values.count+3+i),v) }; bind(stmt,Int32(3*values.count+3),modelID)
            var candidates = SemanticTopK(capacity:max(limit,100))
            var scanned = 0
            var vectorStatus = sqlite3_step(stmt)
            while vectorStatus == SQLITE_ROW {
                defer { vectorStatus = sqlite3_step(stmt) }
                scanned += 1; if scanned % 256 == 0 { try Task.checkCancellation() }
                let size = Int(sqlite3_column_bytes(stmt, 1)); guard size == vector.count * MemoryLayout<Float>.size, let bytes = sqlite3_column_blob(stmt, 1) else { continue }
                let similarity = scorer.score(bytes.assumingMemoryBound(to:Float.self),count:vector.count)
                if similarity > minimumSimilarity, candidates.mayImprove(similarity) { candidates.offer(SemanticCandidate(id:string(stmt,0),similarity:similarity,timestamp:sqlite3_column_double(stmt,2),passage:sqlite3_column_int64(stmt,3) < 0 ? nil : PassageRange(start:Int(sqlite3_column_int64(stmt,3)),length:Int(sqlite3_column_int64(stmt,4))))) }
            }
            guard vectorStatus == SQLITE_DONE else { throw failure() }
            best = candidates.sorted
            }
            for (rank, pair) in best.enumerated() {
                if var hit = scored[pair.id] { hit.score += similarityFusion ? pair.similarity : 1 / Double(60 + rank); hit.match = "hybrid"; hit.passage = pair.passage; scored[pair.id] = hit }
                else if let memory = try getForSearch(pair.id,detail:detail) { scored[pair.id] = SearchHit(memory: memory, score: mode == .semantic || similarityFusion ? pair.similarity : 1 / Double(60 + rank), match: "semantic",passage:pair.passage) }
            }
        }
        try Task.checkCancellation(); execution?(SearchExecution(strategy:strategy,warnings:diagnostics))
        return Array(scored.values.sorted { a,b in a.score != b.score ? a.score > b.score : a.memory.timestamp != b.memory.timestamp ? a.memory.timestamp > b.memory.timestamp : a.id < b.id }.prefix(limit))
        } catch {try Task.checkCancellation();throw error}
    }
    public func matchingCount(_ filter: SearchFilter = SearchFilter()) throws -> Int {
        lock.lock(); defer { lock.unlock() }; try prepareRecordingScope(filter.recordingScope); let (whereSQL,values) = conditions(filter)
        let stmt = try prepare(whereSQL == "1=1" ? "SELECT total FROM memory_statistics WHERE singleton=1" : "SELECT COUNT(*) FROM memories m WHERE \(whereSQL)"); defer { sqlite3_finalize(stmt) }
        for (i,v) in values.enumerated() { bind(stmt,Int32(i+1),v) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt,0)) : 0
    }
    public func vectorCount(modelID: String, filter: SearchFilter = SearchFilter()) throws -> Int {
        lock.lock(); defer { lock.unlock() }; try prepareRecordingScope(filter.recordingScope); let (whereSQL,values) = conditions(filter)
        let sql = whereSQL == "1=1" ? "SELECT COALESCE((SELECT parents FROM vector_statistics WHERE model=?),0)" : "SELECT COUNT(*) FROM memories m CROSS JOIN vector_keys r ON r.memory_id=m.id WHERE r.ordinal=0 AND r.model=? AND \(whereSQL)"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }; bind(stmt,1,modelID); for (i,v) in values.enumerated() { bind(stmt,Int32(i+2),v) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt,0)) : 0
    }
    /// Coverage counts have the same scope as retrieval, independent of query
    /// words. Reuse only within an unchanged transactional metadata/vector state.
    public func indexCoverage(modelID: String, filter: SearchFilter = SearchFilter()) throws -> (indexed:Int,total:Int) {
        try prepareRecordingScope(filter.recordingScope)
        lock.lock(); defer { lock.unlock() }
        try exec("SAVEPOINT coverage_snapshot"); defer { try? exec("RELEASE coverage_snapshot") }
        let state = try prepare("SELECT (SELECT value FROM store_metadata WHERE key='identity'),COALESCE((SELECT MAX(seq) FROM vector_changes),0),(SELECT hex(revision) FROM search_scope_revision WHERE singleton=1)")
        defer { sqlite3_finalize(state) }; guard sqlite3_step(state) == SQLITE_ROW else { throw failure() }
        let (predicate,values) = conditions(filter), revision = string(state,2)
        let key = MetalScopeKey(identity:string(state,0),model:modelID,sequence:sqlite3_column_int64(state,1),revision:revision,predicate:predicate,values:values)
        coverageCache.removeAll { $0.key.identity != key.identity || $0.key.model != key.model || $0.key.sequence != key.sequence || $0.key.revision != key.revision }
        if !revision.isEmpty, let index = coverageCache.firstIndex(where:{$0.key == key}) {
            let cached = coverageCache.remove(at:index); coverageCache.append(cached); return (cached.indexed,cached.total)
        }
        let indexed = try vectorCount(modelID:modelID,filter:filter), total = try matchingCount(filter)
        if !revision.isEmpty { coverageCache.append((key,indexed,total)); if coverageCache.count > 4 { coverageCache.removeFirst() } }
        return (indexed,total)
    }
    public func resolveQueryScope(_ filter: SearchFilter, interpret: Bool = true, now: Date = Date(), timeZone: TimeZone = .current) throws -> QueryResolution {
        try prepareRecordingScope(filter.recordingScope)
        lock.lock(); defer { lock.unlock() }
        try exec("SAVEPOINT query_scope_snapshot"); defer { try? exec("RELEASE query_scope_snapshot") }
        return try QueryScopeResolver.resolve(filter,now:now,timeZone:timeZone,interpret:interpret) { app in
            let exact = try self.prepare("SELECT 1 FROM application_statistics WHERE app=?")
            defer { sqlite3_finalize(exact) }; self.bind(exact,1,app)
            let exactStatus = sqlite3_step(exact)
            if exactStatus == SQLITE_ROW { return app }
            guard exactStatus == SQLITE_DONE else { throw self.failure() }
            // App catalogs are small; Foundation folding handles non-ASCII
            // names which SQLite's built-in NOCASE does not cover.
            let statement = try self.prepare("SELECT app FROM application_statistics ORDER BY app LIMIT 10001")
            defer { sqlite3_finalize(statement) }
            var names = [String](), status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                if names.count%256 == 0 { try Task.checkCancellation() }
                names.append(self.string(statement,0)); status = sqlite3_step(statement)
            }
            guard status == SQLITE_DONE else { throw self.failure() }
            guard names.count <= 10000 else { throw QuerySyntaxError("Choose the application's exact spelling from the application menu.") }
            return try QueryScopeResolver.canonicalAppName(app,names:names)
        }
    }
    public func memoriesNeedingVectors(modelID: String, afterID: String = "", limit: Int = 16) throws -> [Memory] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare("SELECT m.payload FROM memories m LEFT JOIN semantic_vectors v ON v.memory_id=m.id AND v.model=? LEFT JOIN passage_manifests p ON p.memory_id=m.id AND p.model=? AND p.version=? WHERE m.id>? AND ((v.memory_id IS NULL AND NOT(m.embedding IS NOT NULL AND m.embedding_model IS ?)) OR (length(CAST(m.text AS BLOB))>2400 AND p.memory_id IS NULL)) ORDER BY m.id LIMIT ?")
        defer { sqlite3_finalize(stmt) }; bind(stmt,1,modelID); bind(stmt,2,modelID); sqlite3_bind_int(stmt,3,Int32(SemanticPassagePlan.version)); bind(stmt,4,afterID); bind(stmt,5,modelID); sqlite3_bind_int(stmt,6,Int32(min(32,max(1,limit))))
        var memories = [Memory](); while sqlite3_step(stmt) == SQLITE_ROW { memories.append(try decode(stmt)) }; return memories
    }
    @discardableResult public func saveVectors(_ records: [VectorRecord], modelID: String) throws -> Int {
        lock.lock(); defer { lock.unlock() }; try exec("BEGIN IMMEDIATE"); var count = 0
        do {
            for record in records {
                guard !record.vector.isEmpty, record.vector.count <= 8192, record.vector.allSatisfy(\.isFinite), let memory = try get(record.memoryID), memory.contentHash == record.contentHash else { continue }
                let invalidate = try prepare("DELETE FROM semantic_passages WHERE memory_id=? AND model=? AND dimension<>?")
                defer { sqlite3_finalize(invalidate) }; bind(invalidate,1,record.memoryID); bind(invalidate,2,modelID); sqlite3_bind_int(invalidate,3,Int32(record.vector.count))
                guard sqlite3_step(invalidate) == SQLITE_DONE else { throw failure() }
                if sqlite3_changes(db)>0 {
                    let clear = try prepare("DELETE FROM passage_manifests WHERE memory_id=? AND model=?"); defer { sqlite3_finalize(clear) }; bind(clear,1,record.memoryID); bind(clear,2,modelID); guard sqlite3_step(clear) == SQLITE_DONE else { throw failure() }
                }
                let stmt = try prepare("INSERT INTO semantic_vectors(memory_id,model,dimension,vector,content_hash) VALUES(?,?,?,?,?) ON CONFLICT(memory_id,model) DO UPDATE SET dimension=excluded.dimension,vector=excluded.vector,content_hash=excluded.content_hash")
                defer { sqlite3_finalize(stmt) }; bind(stmt,1,record.memoryID); bind(stmt,2,modelID); sqlite3_bind_int(stmt,3,Int32(record.vector.count)); _ = record.vector.withUnsafeBytes { sqlite3_bind_blob(stmt,4,$0.baseAddress,Int32($0.count),transient) }; bind(stmt,5,record.contentHash)
                guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure() }; count += 1
            }
            try exec("COMMIT"); return count
        } catch { try? exec("ROLLBACK"); throw error }
    }
    public func semanticIndexes() throws -> [String:Int] {
        lock.lock(); defer { lock.unlock() }; let stmt = try prepare("SELECT model,parents FROM vector_statistics WHERE parents>0"); defer { sqlite3_finalize(stmt) }; var result = [String:Int](); while sqlite3_step(stmt) == SQLITE_ROW { result[string(stmt,0)] = Int(sqlite3_column_int(stmt,1)) }; return result
    }
    public func timelineSample(_ filter: SearchFilter, limit: Int = 24, detail:SearchDetail = .full) throws -> [Memory] {
        try prepareRecordingScope(filter.recordingScope)
        lock.lock(); defer { lock.unlock() }
        let count = min(100, max(2, limit)), (whereSQL, values) = conditions(filter)
        let payload=detail == .preview ? "COALESCE(preview.payload,m.payload)":"m.payload"
        let previewJoin=detail == .preview ? " LEFT JOIN audio_search_previews preview ON preview.memory_id=m.id":""
        // Rank thin IDs first; never sort every full transcript into a temporary table.
        let stmt = try prepare("WITH ranked AS (SELECT id,ROW_NUMBER() OVER (ORDER BY timestamp,id) AS rn,COUNT(*) OVER () AS total FROM memories m WHERE \(whereSQL)), chosen AS (SELECT id,rn FROM ranked WHERE rn=1 OR rn=total OR (rn-1) % MAX(1,CAST((total-1)/? AS INTEGER))=0) SELECT \(payload) FROM chosen r JOIN memories m ON m.id=r.id\(previewJoin) ORDER BY r.rn")
        defer { sqlite3_finalize(stmt) }
        for (index,value) in values.enumerated() { bind(stmt,Int32(index+1),value) }; sqlite3_bind_int(stmt,Int32(values.count+1),Int32(count-1))
        var memories = [Memory](); while sqlite3_step(stmt) == SQLITE_ROW { memories.append(try decode(stmt)) }
        if memories.count <= count { return memories }
        return (0..<count).map { memories[Int(Double($0)*Double(memories.count-1)/Double(count-1))] }
    }
    private func changeMetadata(_ id:String,preservingPIIScan:Bool=false,change:(inout Memory)->Void) throws {
        lock.lock();defer {lock.unlock()};try exec("BEGIN IMMEDIATE")
        do {if var memory=try get(id) {if memory.kind == .recordingMetadata {try RecordingAffiliationStore.rememberProjection(RoutineDatabase(handle:db!),memory:memory)};change(&memory);try updateMetadata(memory,preservingPIIScan:preservingPIIScan)};try exec("COMMIT")}
        catch {try? exec("ROLLBACK");throw error}
    }
    public func setFavorite(_ id: String, value: Bool) throws {try changeMetadata(id,preservingPIIScan:true) {$0.favorite=value}}
    public func setTags(_ id: String, tags: [String]) throws {try changeMetadata(id) {$0.tags=Array(Set(tags.filter {!$0.isEmpty})).sorted()}}
    public func renameAudioSpeaker(_ id:String,from speaker:String,to name:String,policy:PrivacyPolicy=PrivacyPolicy()) throws -> Memory {
        lock.lock(); defer { lock.unlock() }; try Task.checkCancellation()
        let label=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !label.isEmpty,label.count<=128,!label.utf8.contains(0),!policy.sanitize(label).redacted else { throw OSwindError.invalid("Use a speaker name of 1–128 characters without secrets") }
        try exec("BEGIN IMMEDIATE")
        do {
            guard var memory=try get(id),memory.kind == .audio,var transcript=memory.transcript,transcript.text==memory.text,transcript.segments.contains(where:{$0.speaker==speaker}) else { throw OSwindError.invalid("Speaker or recording no longer exists") }
            guard label==speaker || !transcript.segments.contains(where:{$0.speaker != speaker && $0.speaker.map(SpeakerLabel.key)==SpeakerLabel.key(label)}) else { throw OSwindError.invalid("Another speaker in this recording already has that name") }
            for index in transcript.segments.indices where transcript.segments[index].speaker==speaker { transcript.segments[index].speaker=label }
            if label != speaker { try invalidateAudioEvidence(id) }
            memory.transcript=try transcript.validated(); try Task.checkCancellation(); try updateMetadata(memory); try exec("COMMIT");_ = finishRecapInvalidation(); return memory
        } catch { try? exec("ROLLBACK"); throw error }
    }
    func insertIncomingSource(_ memory:Memory)throws {
        try withRoutineDatabase {_ in try incomingSourceProjection.withSource(memory) {try insertRestoringRecap(memory)}}
    }
    /// Links have already been rebound to authenticated archival originals;
    /// changing only the local provenance encoding preserves the wire version.
    func rebindIncomingRecap(_ before:Memory,to memory:Memory)throws {
        guard before.id==memory.id,before.recap != nil,memory.recap != nil else {throw OSwindError.invalid("Incoming recap metadata differs")}
        var expected=before;expected.recap=memory.recap
        guard expected==memory else {throw OSwindError.invalid("Incoming recap rebinding changed source content")}
        try withRoutineDatabase {_ in
            guard try get(before.id)==before else {throw OSwindError.invalid("Incoming recap changed before rebinding")}
            try incomingSourceProjection.withSource(memory) {try updateMetadata(memory)}
        }
    }
    private func updateMetadata(_ m: Memory,preservingPIIScan:Bool=false) throws {
        lock.lock(); defer { lock.unlock() };let scanToken=preservingPIIScan ? try piiScanFavoriteToken(m.id):nil
        try m.textObservation?.validated(for:m)
        let data=try JSONEncoder().encode(m)
        guard data.count<=Self.maximumRecordBytes else {throw OSwindError.invalid("Memory payload exceeds 128 MiB")}
        guard m.textObservation==nil || data.count<=262144 else {throw OSwindError.invalid("Sampled text payload exceeds 256 KiB")}
        let stmt = try prepare("UPDATE memories SET payload=?,favorite=? WHERE id=?"); defer { sqlite3_finalize(stmt) }
        _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32(data.count), transient) }; sqlite3_bind_int(stmt, 2, m.favorite ? 1 : 0); bind(stmt, 3, m.id); guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure() }; try replaceSpeakerProjection(m); try replaceSearchPreview(m); try replaceVisualProjection(m);if let scanToken {try preservePIIScanAfterFavorite(m.id,token:scanToken)}
    }
    @discardableResult public func deleteAll() throws -> LibraryWipeResult {try wipeLibrary()}
    public func diskBytes(includeStaging:Bool=true) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        let staged=["images","audio","video"].map {root.appendingPathComponent($0).appendingPathComponent(".staging").standardizedFileURL.path}
        var total: Int64 = 0; for case let url as URL in enumerator {
            if !includeStaging,staged.contains(url.standardizedFileURL.path) {enumerator.skipDescendants();continue}
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey,.isRegularFileKey]), values.isRegularFile == true { total += Int64(values.fileSize ?? 0) } }; return total
    }
    /// Counts and extrema are a short consistent SQL snapshot. File traversal
    /// runs after releasing the store lock, so it cannot stall capture/search.
    public func stats(includeDiskUsage: Bool = true) throws -> StoreStats {
        var stats = try metadataStatistics()
        if includeDiskUsage { stats.bytes = diskBytes() }
        return stats
    }
    private func metadataStatistics() throws -> StoreStats {
        lock.lock(); defer { lock.unlock() }
        try exec("SAVEPOINT statistics_snapshot"); defer { try? exec("RELEASE statistics_snapshot") }
        var stats = StoreStats()
        let stmt = try prepare("SELECT total,screens,audio,embedded,(SELECT timestamp FROM memories ORDER BY timestamp LIMIT 1),(SELECT timestamp FROM memories ORDER BY timestamp DESC LIMIT 1) FROM memory_statistics WHERE singleton=1")
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw OSwindError.database("Statistics metadata is missing; reopen or repair the store") }
        stats.count = Int(sqlite3_column_int64(stmt,0)); stats.screenshots = Int(sqlite3_column_int64(stmt,1)); stats.audioSegments = Int(sqlite3_column_int64(stmt,2)); stats.embedded = Int(sqlite3_column_int64(stmt,3))
        if stats.count > 0 { stats.oldest = Date(timeIntervalSince1970:sqlite3_column_double(stmt,4)); stats.newest = Date(timeIntervalSince1970:sqlite3_column_double(stmt,5)) }
        let apps = try prepare("SELECT app,count FROM application_statistics ORDER BY count DESC,app")
        defer { sqlite3_finalize(apps) }; var status = sqlite3_step(apps)
        while status == SQLITE_ROW { stats.apps[string(apps,0)] = Int(sqlite3_column_int64(apps,1)); status = sqlite3_step(apps) }
        guard status == SQLITE_DONE else { throw failure() }; return stats
    }
    public func exportJSON(to url: URL) throws {
        lock.lock(); defer { lock.unlock() }; let stmt = try prepare("SELECT payload FROM memories ORDER BY timestamp"); defer { sqlite3_finalize(stmt) }; var memories = [Memory](); while sqlite3_step(stmt) == SQLITE_ROW { memories.append(try decode(stmt)) }; let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]; encoder.dateEncodingStrategy = .custom { date, encoder in try ISOTime.encode(date,to:encoder) }; try encoder.encode(memories).write(to: url, options: .atomic)
    }
    @discardableResult public func importJSON(from url:URL,embedder:LocalEmbedder?=nil,policy:PrivacyPolicy=PrivacyPolicy(),settingsSnapshot:LibrarySettingsSnapshot?=nil,admission:MediaAdmissionLease?=nil) throws -> Int {try importJSONDetailed(from:url,embedder:embedder,policy:policy,settingsSnapshot:settingsSnapshot,admission:admission).imported}
    public func importJSONDetailed(from url:URL,embedder:LocalEmbedder?=nil,policy:PrivacyPolicy=PrivacyPolicy(),settingsSnapshot:LibrarySettingsSnapshot?=nil,admission:MediaAdmissionLease?=nil) throws -> JSONImportResult {
        try importJSONFile(from:url,embedder:embedder,policy:policy,settingsSnapshot:settingsSnapshot,admission:admission)
    }
    // Internal file-progress seam exercises the actual production admission path.
    func importJSONFile(from url:URL,embedder:LocalEmbedder?=nil,policy:PrivacyPolicy=PrivacyPolicy(),settingsSnapshot:LibrarySettingsSnapshot?=nil,admission:MediaAdmissionLease?=nil,inputProgress:((Int)throws->Void)?=nil) throws -> JSONImportResult {
        try withImportActivity(admission) {activity in
            try validateImportSettings(policy:policy,snapshot:settingsSnapshot)
            let data=try LibraryImportFile.read(url,maximumBytes:LibraryImportFile.jsonMaximumBytes,progress:inputProgress)
            return try importJSONDetailed(data:data,embedder:embedder,policy:policy,settingsSnapshot:settingsSnapshot,admission:activity)
        }
    }
    public func importJSONDetailed(data:Data,embedder:LocalEmbedder?=nil,policy:PrivacyPolicy=PrivacyPolicy(),settingsSnapshot:LibrarySettingsSnapshot?=nil,admission:MediaAdmissionLease?=nil) throws -> JSONImportResult {
        try withImportActivity(admission) {activity in
            try validateImportSettings(policy:policy,snapshot:settingsSnapshot)
            try Task.checkCancellation();guard data.count<=LibraryImportFile.jsonMaximumBytes else {throw OSwindError.invalid("Import exceeds 100 MB")}
            let decoder=JSONDecoder();decoder.dateDecodingStrategy = .custom {try ISOTime.decode(from:$0)}
            let memories:[Memory]
            do {memories=try decoder.decode([Memory].self,from:data)} catch {memories=try JSONDecoder().decode([Memory].self,from:data)}
            return try importDecodedMemoriesDetailed(memories,embedder:embedder,policy:policy,settingsSnapshot:settingsSnapshot,admission:activity)
        }
    }
    /// Optional learned protection is explicit and prospective. The reservation
    /// spans input and every model await; no SQLite lock spans inference.
    public func importJSONDetailed(from url:URL,embedder:LocalEmbedder?=nil,policy:PrivacyPolicy=PrivacyPolicy(),settingsSnapshot:LibrarySettingsSnapshot?=nil,admission:MediaAdmissionLease?=nil,scanner:PIIImportScanner) async throws -> JSONImportResult {
        let reservation=try reserveImportActivity(admission);defer {if reservation.owned {reservation.lease.release()}}
        try validateImportSettings(policy:policy,snapshot:settingsSnapshot)
        let data=try LibraryImportFile.read(url,maximumBytes:LibraryImportFile.jsonMaximumBytes)
        return try await importJSONDetailed(data:data,embedder:embedder,policy:policy,settingsSnapshot:settingsSnapshot,admission:reservation.lease,scanner:scanner)
    }
    public func importJSONDetailed(data:Data,embedder:LocalEmbedder?=nil,policy:PrivacyPolicy=PrivacyPolicy(),settingsSnapshot:LibrarySettingsSnapshot?=nil,admission:MediaAdmissionLease?=nil,scanner:PIIImportScanner) async throws -> JSONImportResult {
        let reservation=try reserveImportActivity(admission);defer {if reservation.owned {reservation.lease.release()}}
        try validateImportSettings(policy:policy,snapshot:settingsSnapshot)
        try Task.checkCancellation();guard data.count<=LibraryImportFile.jsonMaximumBytes else {throw OSwindError.invalid("Import exceeds 100 MB")}
        let decoder=JSONDecoder();decoder.dateDecodingStrategy = .custom {try ISOTime.decode(from:$0)}
        let memories:[Memory]
        do {memories=try decoder.decode([Memory].self,from:data)} catch {memories=try JSONDecoder().decode([Memory].self,from:data)}
        return try await importDecodedMemoriesWithPII(memories,embedder:embedder,policy:policy,settingsSnapshot:settingsSnapshot,admission:reservation.lease,scanner:scanner)
    }
    /// Borrow one reservation through input, decoding and publication. Never
    /// reacquire a shared flock inside an operation: a queued exclusive writer
    /// must not create a nested-lock wait cycle. Caller owns a borrowed lease;
    /// its active state is checked again under its mutex through final commit.
    func reserveImportActivity(_ admission:MediaAdmissionLease?) throws -> (lease:MediaAdmissionLease,owned:Bool) {
        try Task.checkCancellation()
        if let admission {
            try admission.withActive(for:mediaRootIdentity) {};try requireMediaRootIdentity()
            try withRoutineDatabase {_ in ()};return (admission,false)
        }
        return (try mediaWriteLease(),true)
    }
    func withImportActivity<T>(_ admission:MediaAdmissionLease?,_ body:(MediaAdmissionLease)throws->T) throws -> T {
        let reservation=try reserveImportActivity(admission);defer {if reservation.owned {reservation.lease.release()}}
        return try body(reservation.lease)
    }
    func validateImportSettings(policy:PrivacyPolicy,snapshot:LibrarySettingsSnapshot?) throws {
        if let snapshot {try snapshot.withCurrent(root:root,policy:policy) {}}
    }
    private struct ImportPreparation {
        var ordered:[Memory],inputIDs:Set<String>,ids:Set<String>,snapshot:[String:ImportStoredSource]
        let policy:PrivacyPolicy,collectorAdmission:Bool
        var report=JSONImportResult(),blocked=Set<String>(),prepared=[Memory](),incoming=[String:Memory]()
        var scanRecords=[String:PIIScanRecord]()
        var passages=[String:[PassageVector]](),reusedPassages=Set<String>()
    }
    private func beginImportPreparation(_ memories:[Memory],policy:PrivacyPolicy,collectorAdmission:Bool,settingsSnapshot:LibrarySettingsSnapshot?) throws -> ImportPreparation {
        try validateImportSettings(policy:policy,snapshot:settingsSnapshot)
        let ordered=try RecapImport.ordered(memories),inputIDs=Set(memories.map(\.id))
        let ids=inputIDs.union(ordered.flatMap {$0.recap?.sources.map(\.id) ?? []})
        return .init(ordered:ordered,inputIDs:inputIDs,ids:ids,snapshot:try importSourceSnapshot(ids),policy:policy,collectorAdmission:collectorAdmission)
    }
    // No store/activity state mutex spans preparation, including learned awaits.
    func importDecodedMemoriesDetailed(_ memories:[Memory],embedder:LocalEmbedder?,policy:PrivacyPolicy,collectorAdmission:Bool=false,settingsSnapshot:LibrarySettingsSnapshot?=nil,admission:MediaAdmissionLease?=nil,preparationProgress:((Int)throws->Void)?=nil) throws -> JSONImportResult {
        let ingestionEmbedder=settingsSnapshot?.settings.search.provider == .ollama ? nil:embedder
        return try withImportActivity(admission) {activity in
            var context=try beginImportPreparation(memories,policy:policy,collectorAdmission:collectorAdmission,settingsSnapshot:settingsSnapshot)
            for original in context.ordered {
                guard let candidate=try prepareImportCandidate(original,context:&context) else {continue}
                try finishImportCandidate(candidate,context:&context,embedder:ingestionEmbedder)
                try preparationProgress?(context.prepared.count)
            }
            return try commitImport(context,embedder:ingestionEmbedder,settingsSnapshot:settingsSnapshot,activity:activity)
        }
    }
    func importDecodedMemoriesWithPII(_ memories:[Memory],embedder:LocalEmbedder?,policy:PrivacyPolicy,collectorAdmission:Bool=false,settingsSnapshot:LibrarySettingsSnapshot?=nil,admission:MediaAdmissionLease?=nil,scanner:PIIImportScanner) async throws -> JSONImportResult {
        let ingestionEmbedder=settingsSnapshot?.settings.search.provider == .ollama ? nil:embedder
        let reservation=try reserveImportActivity(admission);defer {if reservation.owned {reservation.lease.release()}}
        var context=try beginImportPreparation(memories,policy:policy,collectorAdmission:collectorAdmission,settingsSnapshot:settingsSnapshot)
        context.report.learnedPrivacy = .init(modelID:scanner.modelID,compute:scanner.compute,threshold:scanner.threshold)
        for original in context.ordered {
            guard let candidate=try prepareImportCandidate(original,context:&context) else {continue}
            let result=try await scanner.sanitize(candidate,policy:policy)
            try Task.checkCancellation();try requireMediaRootIdentity();try validateImportSettings(policy:policy,snapshot:settingsSnapshot)
            context.report.learnedPrivacy?.sources+=1
            context.report.learnedPrivacy?.redactedSources += result.redacted ? 1:0
            context.report.learnedPrivacy?.fields+=result.fields;context.report.learnedPrivacy?.windows+=result.windows
            try finishImportCandidate(result.memory,context:&context,embedder:ingestionEmbedder)
            if let prepared=context.prepared.last {context.scanRecords[prepared.id]=try PIIScanRecord(memory:prepared,result:result,scanner:scanner)}
        }
        return try commitImport(context,embedder:ingestionEmbedder,settingsSnapshot:settingsSnapshot,activity:reservation.lease)
    }
    private func prepareImportCandidate(_ original:Memory,context:inout ImportPreparation) throws -> Memory? {
        var m=original
        try Task.checkCancellation()
        let browser=context.collectorAdmission && WindowContext(app:m.app,bundle:m.bundleID,pid:0,title:m.title,url:m.url,accessibilityText:"",secure:false).browser
        if context.policy.exclusion(app:m.bundleID,title:m.title,url:m.url,isBrowser:browser) != nil {context.blocked.insert(m.id);context.report.excluded+=1;return nil}
        if context.collectorAdmission,let previous=context.snapshot[m.id]?.memory {
            guard previous.kind == .note,previous.recap==nil else {throw OSwindError.invalid("Collector source ID belongs to incompatible content")}
            m.favorite=previous.favorite;m.tags=Array(Set(previous.tags+m.tags)).sorted()
        }
        if let recap=m.recap {
            var omit=false
            for reference in recap.sources {
                if context.blocked.contains(reference.id) {omit=true;break}
                guard let current=context.incoming[reference.id] ?? context.snapshot[reference.id]?.memory else {throw OSwindError.invalid("Linked recap import is missing a source. Import the complete JSON library or restore a full backup.")}
                if !context.inputIDs.contains(reference.id),context.policy.exclusion(app:current.bundleID,title:current.title,url:current.url) != nil {omit=true;break}
                if current.evidenceHash != reference.revision {omit=true;break}
            }
            if omit {context.blocked.insert(m.id);context.report.skippedLinkedRecaps+=1;return nil}
        }
        return m
    }
    private func finishImportCandidate(_ original:Memory,context:inout ImportPreparation,embedder:LocalEmbedder?) throws {
        var m=original
        if let visual=m.visualRecording {
            guard m.text==visual.text else {throw OSwindError.invalid("Visual recording and source text differ")}
            let clean=try visual.sanitized(policy:context.policy);m.visualRecording=clean;m.text=clean.text
        } else if let transcript=m.transcript {
            guard m.text==transcript.text else {throw OSwindError.invalid("Transcript and source text differ")}
            let clean=try transcript.sanitized(policy:context.policy).transcript;m.transcript=clean;m.text=clean.text
        } else {m.text=context.policy.sanitize(m.text).text}
        if var recap=m.recap {recap.provider=context.policy.sanitize(recap.provider).text;m.recap=recap}
        m.title=context.policy.sanitize(m.title).text;m.url=m.url.map {context.policy.sanitize($0).text};m.imagePath=nil;m.audioPath=nil;m.videoPath=nil;m.regions=[]
        m.embedding=embedder?.embed(m.searchableText);m.embeddingModel=m.embedding==nil ? nil:embedder?.modelID
        if let embedder,m.embeddingModel==embedder.modelID,SemanticPassagePlan.needed(m) {
            // A short metadata read preserves the existing retry fast path.
            // Never hold this query's mutex over passage/model preparation.
            if try passagesCurrent(m,modelID:embedder.modelID) {context.reusedPassages.insert(m.id)}
            else if let records=try Self.prepareApplePassages(m,embedder:embedder) {context.passages[m.id]=records}
        }
        context.prepared.append(m);context.incoming[m.id]=m;context.report.imported+=1
    }
    private func commitImport(_ context:ImportPreparation,embedder:LocalEmbedder?,settingsSnapshot:LibrarySettingsSnapshot?,activity:MediaAdmissionLease) throws -> JSONImportResult {
        try Task.checkCancellation();try requireMediaRootIdentity()
        // Match audio/visual admission: activity state mutex precedes SQL.
        // Another writer may borrow this same reservation while preparing.
        return try activity.withActive(for:mediaRootIdentity) {
            lock.lock();defer {lock.unlock()};try exec("BEGIN IMMEDIATE")
            do {
                // Full stored payloads include favorite/tags and typed evidence,
                // unlike evidenceHash. Missing targets are fenced as well, so a
                // concurrent insert cannot be silently overwritten by this batch.
                for id in context.ids {
                    try Task.checkCancellation()
                    guard try importStoredSource(id,decodeMemory:false).digest==context.snapshot[id]?.digest else {throw OSwindError.unavailable("An import target or linked source changed during preparation. Retry the import using the current library.")}
                }
                for m in context.prepared {
                    try Task.checkCancellation();try insert(m)
                    if let record=context.scanRecords[m.id] {try savePIIScanRecord(record,for:m.id)}
                    if let embedder {
                        let current=try passagesCurrent(m,modelID:embedder.modelID)
                        if context.reusedPassages.contains(m.id),!current {throw OSwindError.unavailable("An import passage index changed during preparation. Retry the import using the current library.")}
                        if !current,let records=context.passages[m.id] {_ = try savePassages(memory:m,modelID:embedder.modelID,records:records)}
                    }
                }
                try Task.checkCancellation();try requireMediaRootIdentity()
                if let settingsSnapshot {try settingsSnapshot.withCurrent(root:root,policy:context.policy) {try exec("COMMIT")}}
                else {try exec("COMMIT")}
                _ = finishRecapInvalidation();return context.report
            } catch {try? exec("ROLLBACK");throw error}
        }
    }

    private struct ImportStoredSource {
        var digest:Data?
        var memory:Memory?
    }
    /// Called only while holding the store mutex and a read/write transaction.
    private func importStoredSource(_ id:String,decodeMemory:Bool=true) throws -> ImportStoredSource {
        let stmt=try prepare("SELECT payload FROM memories WHERE id=?");defer {sqlite3_finalize(stmt)};bind(stmt,1,id)
        switch sqlite3_step(stmt) {
        case SQLITE_DONE:return .init()
        case SQLITE_ROW:
            guard let bytes=sqlite3_column_blob(stmt,0) else {throw OSwindError.database("Missing import target payload")}
            let data=Data(bytes:bytes,count:Int(sqlite3_column_bytes(stmt,0)))
            return .init(digest:Data(SHA256.hash(data:data)),memory:decodeMemory ? try JSONDecoder().decode(Memory.self,from:data):nil)
        default:throw failure()
        }
    }
    private func importSourceSnapshot(_ ids:Set<String>) throws -> [String:ImportStoredSource] {
        lock.lock();defer {lock.unlock()};try Task.checkCancellation();try exec("BEGIN")
        do {
            var result=[String:ImportStoredSource]()
            for id in ids {try Task.checkCancellation();result[id]=try importStoredSource(id)}
            try exec("COMMIT");return result
        } catch {try? exec("ROLLBACK");throw error}
    }

}

extension MemoryStore {
    public var searchIndexStatus: SearchIndexStatus { annCache.status }
    @discardableResult public func buildSearchIndex(modelID: String, dimensions: Int, rebuild: Bool = false, allowLowPower: Bool = false) async throws -> SearchIndexStatus {
        let count = try vectorEntityCount(modelID:modelID)
        guard count > 0 else { throw OSwindError.unavailable("No vectors exist for this model. Build its embedding index first.") }
        annCache.prepare(modelID:modelID,dimensions:dimensions,count:count,force:rebuild,allowLowPower:allowLowPower,replayAll:true,resumeBuild:true)
        return try await annCache.waitForBuild()
    }
    public func embeddingDimensions(modelID: String) throws -> Int? {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare("SELECT dimension FROM semantic_vectors WHERE model=? LIMIT 1"); defer { sqlite3_finalize(stmt) }; bind(stmt,1,modelID)
        if sqlite3_step(stmt) == SQLITE_ROW { return Int(sqlite3_column_int(stmt,0)) }
        let legacy = try prepare("SELECT length(embedding)/4 FROM memories WHERE embedding_model=? AND embedding IS NOT NULL LIMIT 1"); defer { sqlite3_finalize(legacy) }; bind(legacy,1,modelID)
        return sqlite3_step(legacy) == SQLITE_ROW ? Int(sqlite3_column_int(legacy,0)) : nil
    }
    public func cancelSearchIndexBuild(pauseAutomatic: Bool = false) { annCache.cancel(pauseAutomatic:pauseAutomatic) }
    public func releaseSearchIndex() { lock.lock(); metalScopeCache = nil; coverageCache.removeAll(); lock.unlock(); annCache.reset() }
    public func checkpointSearchIndexIfIdle(allowLowPower: Bool = false) throws {try withRoutineDatabase {_ in try annCache.checkpointIfIdle(allowLowPower:allowLowPower)}}
}

extension MemoryStore {
    public func createChat(title: String = "New conversation") throws -> ChatSession {
        lock.lock(); defer { lock.unlock() }
        let session = ChatSession(id:UUID().uuidString,title:String(title.prefix(160)),created:Date(),updated:Date(),turnCount:0)
        let stmt = try prepare("INSERT INTO chat_sessions(id,title,created,updated) VALUES(?,?,?,?)"); defer { sqlite3_finalize(stmt) }
        bind(stmt,1,session.id); bind(stmt,2,session.title); sqlite3_bind_double(stmt,3,session.created.timeIntervalSince1970); sqlite3_bind_double(stmt,4,session.updated.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure() }; return session
    }
    public func chats(limit: Int = 100) throws -> [ChatSession] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare("SELECT s.id,s.title,s.created,s.updated,COUNT(t.id) FROM chat_sessions s LEFT JOIN chat_turns t ON t.session_id=s.id GROUP BY s.id ORDER BY s.updated DESC,s.id LIMIT ?"); defer { sqlite3_finalize(stmt) }; sqlite3_bind_int(stmt,1,Int32(min(500,max(1,limit))))
        var sessions = [ChatSession]()
        while sqlite3_step(stmt) == SQLITE_ROW { sessions.append(ChatSession(id:string(stmt,0),title:string(stmt,1),created:Date(timeIntervalSince1970:sqlite3_column_double(stmt,2)),updated:Date(timeIntervalSince1970:sqlite3_column_double(stmt,3)),turnCount:Int(sqlite3_column_int(stmt,4)))) }
        return sessions
    }
    public func chat(_ id: String) throws -> ChatSession? {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare("SELECT title,created,updated,(SELECT COUNT(*) FROM chat_turns WHERE session_id=?) FROM chat_sessions WHERE id=?"); defer { sqlite3_finalize(stmt) }; bind(stmt,1,id); bind(stmt,2,id)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return ChatSession(id:id,title:string(stmt,0),created:Date(timeIntervalSince1970:sqlite3_column_double(stmt,1)),updated:Date(timeIntervalSince1970:sqlite3_column_double(stmt,2)),turnCount:Int(sqlite3_column_int(stmt,3)))
    }
    public func deleteChat(_ id: String) throws {
        try withRoutineDatabase {db in try db.transaction {
            try RoutineRunOriginalStore(db:db).forEachLinkedRun(chatID:id) {local,original,before in
                _=try detachRunOriginalConversation(local,from:id,original:original,before:before,db:db)
            }
            let stmt=try db.statement("DELETE FROM chat_sessions WHERE id=?");defer {sqlite3_finalize(stmt)};db.bind(stmt,1,id);try db.done(stmt)
        }}
    }
    /// A rejected first answer must not leave an empty conversation. Existing
    /// callers' outer transactions retain ownership through a savepoint.
    @discardableResult public func saveChatTurn(sessionID:String?=nil,question:String,answer:Answer,filter:SearchFilter=SearchFilter(),policy:PrivacyPolicy=PrivacyPolicy())throws->ChatTurn {
        try Task.checkCancellation();lock.lock();defer {lock.unlock()}
        guard db != nil else {throw OSwindError.unavailable("The library connection is closed")}
        let ownsTransaction=sqlite3_get_autocommit(db) != 0
        try exec(ownsTransaction ? "BEGIN IMMEDIATE":"SAVEPOINT chat_admission")
        do {
            try Task.checkCancellation()
            let id:String
            if let sessionID {id=sessionID}else {id=try createChat().id}
            let turn=try appendChatTurn(sessionID:id,question:question,answer:answer,filter:filter,policy:policy)
            try Task.checkCancellation();try exec(ownsTransaction ? "COMMIT":"RELEASE chat_admission")
            return turn
        }catch {try? exec(ownsTransaction ? "ROLLBACK":"ROLLBACK TO chat_admission; RELEASE chat_admission");throw error}
    }
    @discardableResult public func appendChatTurn(sessionID: String, question: String, answer: Answer, filter: SearchFilter = SearchFilter(), policy: PrivacyPolicy = PrivacyPolicy()) throws -> ChatTurn {
        lock.lock(); defer { lock.unlock() }
        guard !question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, question.count <= 8000, answer.text.count <= 100000, answer.sources.count <= 60 else { throw OSwindError.invalid("Invalid conversation turn size") }
        guard db != nil else {throw OSwindError.unavailable("The library connection is closed")}
        let ownsTransaction=sqlite3_get_autocommit(db) != 0
        try exec(ownsTransaction ? "BEGIN IMMEDIATE":"SAVEPOINT chat_append")
        do {
            guard let session = try chat(sessionID) else { throw OSwindError.invalid("Conversation no longer exists") }
            for hit in answer.sources { guard hit.memory.searchPreview==nil,hit.memory.originalEvidence==nil,let current = try get(hit.id), current.evidenceHash == hit.memory.evidenceHash else { throw OSwindError.unavailable("Evidence changed during the answer. Ask again using the remaining memories.") } }
            var scope = answer.resolution?.filter ?? filter; scope.query = ""
            let previous=try prepare("SELECT payload FROM chat_turns WHERE session_id=? ORDER BY timestamp DESC,id DESC LIMIT 1")
            defer {sqlite3_finalize(previous)};bind(previous,1,sessionID)
            let previousStatus=sqlite3_step(previous)
            if previousStatus==SQLITE_ROW {
                guard let bytes=sqlite3_column_blob(previous,0) else {throw OSwindError.database("Missing previous conversation scope")}
                let payload=try JSONDecoder().decode(ChatPayload.self,from:Data(bytes:bytes,count:Int(sqlite3_column_bytes(previous,0))))
                if let retained=payload.filter.recordingScope,scope.recordingScope != retained {throw OSwindError.invalid("A recording conversation must retain its scope. Start a new conversation to search elsewhere.")}
            }else if previousStatus != SQLITE_DONE {throw failure()}
            if let requested=filter.recordingScope,scope.recordingScope != requested {throw OSwindError.invalid("An answer cannot change its recording scope")}
            if let recording=scope.recordingScope {for hit in answer.sources {guard let current=try get(hit.id),recording.matches(current) else {throw OSwindError.unavailable("Evidence is outside the selected recording")}}}
            scope.speaker=scope.speaker.map { policy.sanitize($0).text }
            let payload = ChatPayload(question:policy.sanitize(question).text,text:policy.sanitize(answer.text).text,provider:answer.provider,duration:answer.duration,warnings:answer.warnings,filter:scope,timeZone:answer.resolution?.timeZone)
            let id = UUID().uuidString, timestamp = Date(), data = try JSONEncoder().encode(payload)
            let stmt = try prepare("INSERT INTO chat_turns(id,session_id,timestamp,payload) VALUES(?,?,?,?)"); defer { sqlite3_finalize(stmt) }
            bind(stmt,1,id); bind(stmt,2,sessionID); sqlite3_bind_double(stmt,3,timestamp.timeIntervalSince1970); _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt,4,$0.baseAddress,Int32(data.count),transient) }; guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure() }
            for (ordinal,hit) in answer.sources.enumerated() {
                let source = try prepare("INSERT INTO chat_sources(turn_id,memory_id,ordinal,score,match,passage_start,passage_length) VALUES(?,?,?,?,?,?,?)"); defer { sqlite3_finalize(source) }
                bind(source,1,id); bind(source,2,hit.id); sqlite3_bind_int(source,3,Int32(ordinal)); sqlite3_bind_double(source,4,hit.score); bind(source,5,hit.match)
                if let passage = hit.passage, passage.text(in:hit.memory.text) != nil { sqlite3_bind_int64(source,6,Int64(passage.start)); sqlite3_bind_int64(source,7,Int64(passage.length)) }
                guard sqlite3_step(source) == SQLITE_DONE else { throw failure() }
            }
            let update = try prepare("UPDATE chat_sessions SET title=?,updated=? WHERE id=?"); defer { sqlite3_finalize(update) }
            bind(update,1,session.turnCount == 0 ? String(payload.question.replacingOccurrences(of:"\n",with:" ").prefix(80)) : session.title); sqlite3_bind_double(update,2,timestamp.timeIntervalSince1970); bind(update,3,sessionID); guard sqlite3_step(update) == SQLITE_DONE else { throw failure() }
            try exec(ownsTransaction ? "COMMIT":"RELEASE chat_append")
            var cleanAnswer = answer; cleanAnswer.text = payload.text
            if var resolution = cleanAnswer.resolution {
                if resolution.originalQuery != payload.question { resolution.clauses = [] }
                resolution.originalQuery = payload.question; resolution.filter = scope
                cleanAnswer.resolution = resolution
            }
            return ChatTurn(id:id,sessionID:sessionID,timestamp:timestamp,question:payload.question,answer:cleanAnswer,filter:scope,timeZone:payload.timeZone)
        } catch { try? exec(ownsTransaction ? "ROLLBACK":"ROLLBACK TO chat_append; RELEASE chat_append"); throw error }
    }
    public func chatTurns(_ sessionID:String,limit:Int=100,turnID:String?=nil) throws -> [ChatTurn] {
        lock.lock(); defer { lock.unlock() }
        let selector=turnID==nil ? "":" AND id=?"
        let stmt=try prepare("SELECT id,timestamp,payload FROM chat_turns WHERE session_id=?\(selector) ORDER BY timestamp DESC,id DESC LIMIT ?");defer {sqlite3_finalize(stmt)};bind(stmt,1,sessionID)
        if let turnID {bind(stmt,2,turnID)};sqlite3_bind_int(stmt,turnID==nil ? 2:3,Int32(min(1000,max(1,limit))))
        var turns = [ChatTurn]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = string(stmt,0), date = Date(timeIntervalSince1970:sqlite3_column_double(stmt,1))
            guard let bytes = sqlite3_column_blob(stmt,2) else { throw OSwindError.database("Missing conversation payload") }
            let payload = try JSONDecoder().decode(ChatPayload.self,from:Data(bytes:bytes,count:Int(sqlite3_column_bytes(stmt,2))))
            let source = try prepare("SELECT m.payload,s.score,s.match,s.passage_start,s.passage_length,s.historical_handle,s.owner_id FROM chat_sources s LEFT JOIN memories m ON m.id=s.memory_id WHERE s.turn_id=? ORDER BY s.ordinal"); defer { sqlite3_finalize(source) }; bind(source,1,id)
            var hits = [SearchHit]()
            var status=sqlite3_step(source)
            while status == SQLITE_ROW {
                let memory:Memory
                if sqlite3_column_type(source,5) != SQLITE_NULL {memory=try withRoutineDatabase {try historicalEvidence($0,string(source,5),sourceID:string(source,6)).memory}}
                else {memory=try decode(source)}
                let passage=sqlite3_column_type(source,3) == SQLITE_NULL ? nil:PassageRange(start:Int(sqlite3_column_int64(source,3)),length:Int(sqlite3_column_int64(source,4)))
                guard passage.map({$0.text(in:memory.text) != nil}) ?? true else {throw OSwindError.unavailable("The saved citation passage is unavailable")}
                hits.append(SearchHit(memory:memory,score:sqlite3_column_double(source,1),match:string(source,2),passage:passage));status=sqlite3_step(source)
            }
            guard status==SQLITE_DONE else {throw OSwindError.unavailable("Historical citation bindings are incomplete")}
            turns.append(ChatTurn(id:id,sessionID:sessionID,timestamp:date,question:payload.question,answer:Answer(text:payload.text,sources:hits,provider:payload.provider,duration:payload.duration,warnings:payload.warnings),filter:payload.filter,timeZone:payload.timeZone))
        }
        return turns.reversed()
    }
}

extension MemoryStore {
    /// Called inside the search's SQL snapshot. Only current, matching rows can
    /// become evidence. Mutations newer than the graph are searched exactly.
    func indexedCandidates(_ filter: SearchFilter, modelID: String, dimensions: Int, scorer: CosineScorer, minimumSimilarity: Double, limit: Int, expression:SearchExpressionPlan? = nil, strategy: (String) -> Void = { _ in }) throws -> [SemanticCandidate]? {
        lock.lock(); defer { lock.unlock() }
        let ownsExpression = expression?.hasConstraints == true && expression?.materialized == false
        var scopedExpression = expression
        try exec("SAVEPOINT index_candidate_snapshot"); defer {
            if ownsExpression { try? exec("DELETE FROM temp.search_expression_scope") }
            try? exec("RELEASE index_candidate_snapshot")
        }
        if let expression { scopedExpression = try materializeExpression(expression) }
        let state = try prepare("SELECT (SELECT value FROM store_metadata WHERE key='identity'),COALESCE((SELECT MAX(seq) FROM vector_changes),0),(SELECT hex(revision) FROM search_scope_revision WHERE singleton=1)")
        defer { sqlite3_finalize(state) }
        guard sqlite3_step(state) == SQLITE_ROW else { throw failure() }
        let identity = string(state,0), head = sqlite3_column_int64(state,1), scopeRevision = string(state,2), (whereSQL,values) = conditions(filter,expression:scopedExpression)
        return try annCache.withReady(modelID:modelID,dimensions:dimensions,identity:identity,snapshotHead:head) { native,sequence -> [SemanticCandidate]? in
            strategy(native.strategy)
            let keyCount = min(2000,max(100,limit*2))
            var keys: [UInt64]
            if whereSQL == "1=1" { keys = try native.search(scorer.queryVector,count:keyCount) }
            else if native is MetalFlatIndex {
                let scopeKey = MetalScopeKey(identity:identity,model:modelID,sequence:sequence,revision:scopeRevision,predicate:whereSQL,values:values,expression:scopedExpression?.cacheIdentity)
                let allowedKeys: Set<UInt64>
                if !scopeRevision.isEmpty, let cached = metalScopeCache?.lookup(scopeKey) { allowedKeys = cached }
                else {
                    // One bounded mask, invalidated by transactional metadata
                    // nonce and graph replay sequence. Soft ranking words are
                    // excluded; required phrase/Boolean predicates and values
                    // are part of the key, so constraints never reuse a wrong mask.
                    let allowed = try prepare("SELECT r.key FROM vector_keys r JOIN memories m ON m.id=r.memory_id WHERE r.model=? AND r.revision<=? AND \(whereSQL)")
                    defer { sqlite3_finalize(allowed) }; bind(allowed,1,modelID); sqlite3_bind_int64(allowed,2,sequence)
                    for (i,value) in values.enumerated() { bind(allowed,Int32(i+3),value) }
                    var loaded = Set<UInt64>(), status = sqlite3_step(allowed)
                    while status == SQLITE_ROW {
                        if loaded.count%4096 == 0 { try Task.checkCancellation() }
                        // Avoid a large unbounded CPU allocation on high-volume
                        // low-dimensional archives. Full exact stays available.
                        if loaded.count >= 2_000_000 { metalScopeCache = nil; return nil }
                        let key = sqlite3_column_int64(allowed,0); if key > 0 { loaded.insert(UInt64(key)) }; status = sqlite3_step(allowed)
                    }
                    guard status == SQLITE_DONE else { throw failure() }
                    allowedKeys = loaded
                    if !scopeRevision.isEmpty {
                        if metalScopeCache == nil { metalScopeCache = MetalScopeCache() }
                        metalScopeCache?.insert(MetalScopeSnapshot(key:scopeKey,allowed:loaded))
                    }
                }
                keys = try native.search(scorer.queryVector,count:keyCount,include:{ allowedKeys.contains($0) })
            }
            else {
                let allowed = try prepare("SELECT 1 FROM vector_keys r JOIN memories m ON m.id=r.memory_id WHERE r.key=? AND r.model=? AND r.revision<=? AND \(whereSQL)")
                defer { sqlite3_finalize(allowed) }; var databaseError: Error?; let filterLock = NSLock()
                keys = try native.search(scorer.queryVector,count:keyCount) { key in
                    guard key <= UInt64(Int64.max) else { return false }
                    filterLock.lock(); defer { filterLock.unlock() }
                    sqlite3_reset(allowed); sqlite3_clear_bindings(allowed); sqlite3_bind_int64(allowed,1,Int64(key)); self.bind(allowed,2,modelID); sqlite3_bind_int64(allowed,3,sequence)
                    for (i,value) in values.enumerated() { self.bind(allowed,Int32(i+4),value) }
                    let status = sqlite3_step(allowed)
                    if status != SQLITE_ROW && status != SQLITE_DONE { databaseError = self.failure() }
                    return status == SQLITE_ROW
                }
                if let databaseError { throw databaseError }
            }
            let select = VectorCandidateSQL.select()
            let candidate = try prepare(select+" WHERE r.key=? AND r.model=? AND r.revision<=? AND \(whereSQL)")
            defer { sqlite3_finalize(candidate) }; var best = SemanticTopK(capacity:limit), validParents = Set<String>()
            func consume(_ stmt: OpaquePointer) {
                guard sqlite3_column_bytes(stmt,1) == dimensions*MemoryLayout<Float>.size, let bytes = sqlite3_column_blob(stmt,1) else { return }
                let id = string(stmt,0); validParents.insert(id)
                let score = scorer.score(bytes.assumingMemoryBound(to:Float.self),count:dimensions)
                if score > minimumSimilarity, best.mayImprove(score) { best.offer(SemanticCandidate(id:id,similarity:score,timestamp:sqlite3_column_double(stmt,2),passage:sqlite3_column_int64(stmt,3) < 0 ? nil : PassageRange(start:Int(sqlite3_column_int64(stmt,3)),length:Int(sqlite3_column_int64(stmt,4))))) }
            }
            for key in keys {
                try Task.checkCancellation()
                guard key <= UInt64(Int64.max) else { continue }
                sqlite3_reset(candidate); sqlite3_clear_bindings(candidate); sqlite3_bind_int64(candidate,1,Int64(key)); bind(candidate,2,modelID); sqlite3_bind_int64(candidate,3,sequence)
                for (i,value) in values.enumerated() { bind(candidate,Int32(i+4),value) }
                let status = sqlite3_step(candidate)
                if status == SQLITE_ROW { consume(candidate) } else if status != SQLITE_DONE { throw failure() }
            }
            let nativeValid = validParents.count
            // A bounded recent sample keeps repeated identical captures from
            // arbitrarily hiding the newest source behind native tie ordering.
            let recent = try prepare(VectorCandidateSQL.recent(appScoped:filter.app != nil,predicate:whereSQL))
            defer { sqlite3_finalize(recent) }; bind(recent,1,modelID); sqlite3_bind_int64(recent,2,sequence)
            for (i,value) in values.enumerated() { bind(recent,Int32(i+3),value) }
            var recentStatus = sqlite3_step(recent)
            while recentStatus == SQLITE_ROW { consume(recent); recentStatus = sqlite3_step(recent) }
            guard recentStatus == SQLITE_DONE else { throw failure() }
            // Large concurrent backfills deliberately fall back to a full exact
            // scan rather than silently dropping new evidence.
            let delta = try prepare(select+" WHERE r.model=? AND r.revision>? AND \(whereSQL) LIMIT 5001")
            defer { sqlite3_finalize(delta) }; bind(delta,1,modelID); sqlite3_bind_int64(delta,2,sequence)
            for (i,value) in values.enumerated() { bind(delta,Int32(i+3),value) }
            var changed = 0, status = sqlite3_step(delta)
            while status == SQLITE_ROW { changed += 1; if changed % 256 == 0 { try Task.checkCancellation() }; if changed > 5000 { return nil }; consume(delta); status = sqlite3_step(delta) }
            guard status == SQLITE_DONE else { throw failure() }
            if !(native is MetalFlatIndex) && keys.count == keyCount {
                let parents = try vectorCount(modelID:modelID,filter:filter)
                if nativeValid < min(limit,parents) { return nil }
            }
            return best.sorted
        } ?? nil
    }
}

extension MemoryStore {
    func vectorEntityCount(modelID: String) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare("SELECT COALESCE((SELECT entities FROM vector_statistics WHERE model=?),0)"); defer { sqlite3_finalize(stmt) }; bind(stmt,1,modelID)
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw failure() }; return Int(sqlite3_column_int64(stmt,0))
    }
    func passagesCurrent(_ memory: Memory, modelID: String) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        if !SemanticPassagePlan.needed(memory) { return true }
        let stmt = try prepare("SELECT 1 FROM passage_manifests WHERE memory_id=? AND model=? AND content_hash=? AND version=?")
        defer { sqlite3_finalize(stmt) }; bind(stmt,1,memory.id); bind(stmt,2,modelID); bind(stmt,3,memory.contentHash); sqlite3_bind_int(stmt,4,Int32(SemanticPassagePlan.version))
        return sqlite3_step(stmt) == SQLITE_ROW
    }
    public func passageBacklog(modelID: String, filter: SearchFilter) throws -> Int {
        lock.lock(); defer { lock.unlock() }; try prepareRecordingScope(filter.recordingScope); let (predicate,values) = conditions(filter)
        // UTF-8 length is a conservative fast upper bound; a short multibyte
        // record receives an empty completion manifest during its next pass.
        let stmt = try prepare("SELECT COUNT(*) FROM memories m INDEXED BY memories_passage_candidates WHERE \(predicate) AND length(CAST(m.text AS BLOB))>2400 AND NOT EXISTS(SELECT 1 FROM passage_manifests p WHERE p.memory_id=m.id AND p.model=? AND p.version=?)")
        defer { sqlite3_finalize(stmt) }; for (i,value) in values.enumerated() { bind(stmt,Int32(i+1),value) }; bind(stmt,Int32(values.count+1),modelID); sqlite3_bind_int(stmt,Int32(values.count+2),Int32(SemanticPassagePlan.version))
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw failure() }; return Int(sqlite3_column_int64(stmt,0))
    }
    /// Replace all passages atomically only while the source revision and base
    /// vector still match. Cancellation saves earlier sources, never half a source.
    @discardableResult func savePassages(memory: Memory, modelID: String, records: [PassageVector]) throws -> Bool {
        let plan = SemanticPassagePlan.make(memory)
        guard records.count == plan.count, zip(records,plan).allSatisfy({ $0.range == $1.range }), records.allSatisfy({ (1...8192).contains($0.vector.count) && CosineScorer($0.vector) != nil }), Set(records.map { $0.vector.count }).count <= 1 else { throw OSwindError.invalid("Invalid or incomplete passage vectors") }
        lock.lock(); defer { lock.unlock() }; try Task.checkCancellation(); try exec("SAVEPOINT passage_commit")
        do {
            guard let current = try get(memory.id), current.contentHash == memory.contentHash else { try exec("RELEASE passage_commit"); return false }
            let base = try prepare("SELECT length(COALESCE(v.vector,CASE WHEN m.embedding_model=? THEN m.embedding END))/4 FROM memories m LEFT JOIN semantic_vectors v ON v.memory_id=m.id AND v.model=? WHERE m.id=?")
            defer { sqlite3_finalize(base) }; bind(base,1,modelID); bind(base,2,modelID); bind(base,3,memory.id)
            guard sqlite3_step(base) == SQLITE_ROW, sqlite3_column_int(base,0)>0, records.first.map({$0.vector.count == Int(sqlite3_column_int(base,0))}) ?? true else { throw OSwindError.invalid("Passage and source vector dimensions must match") }
            let remove = try prepare("DELETE FROM semantic_passages WHERE memory_id=? AND model=?"); defer { sqlite3_finalize(remove) }; bind(remove,1,memory.id); bind(remove,2,modelID); guard sqlite3_step(remove) == SQLITE_DONE else { throw failure() }
            let insert = try prepare("INSERT INTO semantic_passages(memory_id,model,ordinal,start,length,dimension,vector) VALUES(?,?,?,?,?,?,?)"); defer { sqlite3_finalize(insert) }
            for (i,record) in records.enumerated() {
                if i%64 == 0 { try Task.checkCancellation() }
                sqlite3_reset(insert); sqlite3_clear_bindings(insert); bind(insert,1,memory.id); bind(insert,2,modelID); sqlite3_bind_int(insert,3,Int32(i+1)); sqlite3_bind_int64(insert,4,Int64(record.range.start)); sqlite3_bind_int64(insert,5,Int64(record.range.length)); sqlite3_bind_int(insert,6,Int32(record.vector.count)); _ = record.vector.withUnsafeBytes { sqlite3_bind_blob(insert,7,$0.baseAddress,Int32($0.count),transient) }; guard sqlite3_step(insert) == SQLITE_DONE else { throw failure() }
            }
            let manifest = try prepare("INSERT INTO passage_manifests(memory_id,model,content_hash,version,count) VALUES(?,?,?,?,?) ON CONFLICT(memory_id,model) DO UPDATE SET content_hash=excluded.content_hash,version=excluded.version,count=excluded.count")
            defer { sqlite3_finalize(manifest) }; bind(manifest,1,memory.id); bind(manifest,2,modelID); bind(manifest,3,memory.contentHash); sqlite3_bind_int(manifest,4,Int32(SemanticPassagePlan.version)); sqlite3_bind_int(manifest,5,Int32(records.count)); guard sqlite3_step(manifest) == SQLITE_DONE else { throw failure() }
            try Task.checkCancellation(); try exec("RELEASE passage_commit"); return true
        } catch { try? exec("ROLLBACK TO passage_commit; RELEASE passage_commit"); throw error }
    }
}

extension MemoryStore {
    func indexApplePassages(_ memory: Memory, embedder: LocalEmbedder) throws {
        guard memory.embeddingModel == embedder.modelID, SemanticPassagePlan.needed(memory), try !passagesCurrent(memory,modelID:embedder.modelID) else { return }
        guard let records=try Self.prepareApplePassages(memory,embedder:embedder) else {return}
        _ = try savePassages(memory:memory,modelID:embedder.modelID,records:records)
    }
    private static func prepareApplePassages(_ memory:Memory,embedder:LocalEmbedder) throws -> [PassageVector]? {
        guard memory.embeddingModel==embedder.modelID,SemanticPassagePlan.needed(memory) else {return nil}
        var records = [PassageVector]()
        for passage in SemanticPassagePlan.make(memory) {
            try Task.checkCancellation()
            guard let vector = embedder.embed(passage.input) else { throw OSwindError.unavailable("Apple passage embeddings unavailable") }
            records.append(PassageVector(range:passage.range,vector:vector))
        }
        return records
    }
}

extension MemoryStore {
    /// Only the fresh, unpublished restore library uses this operation.
    func withRestoreTransaction(_ body: (OpaquePointer) throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        guard let db, try matchingCount()==0 else { throw OSwindError.invalid("Restore requires an empty unpublished library") }
        // A private single-writer restore does not need WAL. Rollback can then
        // discard newly appended pages without a large checkpoint on cancel.
        try exec("PRAGMA journal_mode=DELETE; PRAGMA synchronous=FULL; PRAGMA cache_size=-8192; BEGIN IMMEDIATE;")
        sqlite3_progress_handler(db,1000,{ _ in Task.isCancelled ? 1 : 0 },nil)
        defer { sqlite3_progress_handler(db,0,nil,nil) }
        do { try body(db); try Task.checkCancellation(); try exec("COMMIT") }
        catch { sqlite3_progress_handler(db,0,nil,nil); try? exec("ROLLBACK"); try Task.checkCancellation(); throw error }
    }
    func sealRestoredLibrary() throws {
        lock.lock(); defer { lock.unlock() }
        guard let db else { throw OSwindError.database("Restore library is closed") }
        sqlite3_progress_handler(db,1000,{ _ in Task.isCancelled ? 1 : 0 },nil)
        defer { if let db = self.db { sqlite3_progress_handler(db,0,nil,nil) } }
        let integrity = try prepare("PRAGMA quick_check")
        guard sqlite3_step(integrity)==SQLITE_ROW, string(integrity,0)=="ok", sqlite3_step(integrity)==SQLITE_DONE else { sqlite3_finalize(integrity); try Task.checkCancellation(); throw OSwindError.database("Restored library integrity check failed") }
        sqlite3_finalize(integrity)
        let foreign = try prepare("PRAGMA foreign_key_check")
        let status = sqlite3_step(foreign); sqlite3_finalize(foreign)
        guard status==SQLITE_DONE else { throw OSwindError.database("Restored library has invalid source references") }
        try Task.checkCancellation()
        // All prepared statements must close before the folder is published.
        sqlite3_progress_handler(db,0,nil,nil)
        guard sqlite3_close(db)==SQLITE_OK else { throw failure() }; self.db = nil
    }
    func discardRestoreConnection() {
        lock.lock(); defer { lock.unlock() }; if let db { sqlite3_close_v2(db); self.db = nil }
    }
}
