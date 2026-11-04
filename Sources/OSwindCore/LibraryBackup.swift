import Foundation
import CSQLite

public struct LibraryBackupProgress: Sendable {
    public var phase: String
    public var completedItems: Int64
    public var totalItems: Int64
    public var unit: String
    public var copiedBytes: Int64
    public var attempt: Int
    public init(phase: String, completedItems: Int64 = 0, totalItems: Int64 = 0, copiedBytes: Int64 = 0, attempt: Int = 1, unit: String = "files") {
        self.phase = phase; self.completedItems = completedItems; self.totalItems = totalItems; self.copiedBytes = copiedBytes; self.attempt = attempt; self.unit = unit
    }
}
public struct LibraryBackupInfo: Codable, Sendable {
    public var formatVersion: Int
    public var createdAt: String
    public var sourceSchema: Int
    public var memories: Int64
    public var conversations: Int64
    public var turns: Int64
    public var mediaFiles: Int64
    public var payloadBytes: Int64
    public var encryption: String
    public var archiveFingerprint: String? = nil
    public var discardedVisualIndexes:Int64? = nil
}
struct LibraryBackupHeader: Codable {
    var format = "OSwind library backup"
    var info: LibraryBackupInfo
    var database: BackupFileDigest
    var settings: BackupFileDigest
    var manifest: BackupFileDigest
    func validate() throws {
        guard format == "OSwind library backup", info.formatVersion == 1, (6...MemoryStore.maximumSupportedSchemaVersion).contains(info.sourceSchema), info.encryption == "none", info.archiveFingerprint == nil,
              [info.memories,info.conversations,info.turns,info.mediaFiles,info.payloadBytes,database.bytes,settings.bytes,manifest.bytes].allSatisfy({$0>=0}), database.bytes >= 100, settings.bytes <= 1_048_576,
              [database,settings,manifest].allSatisfy({$0.sha256.count==64 && $0.sha256.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)})}) else { throw BackupFileError.invalid("Unsupported or invalid library backup header") }
        _ = try QueryScopeResolver.instant(info.createdAt)
    }
}
enum BackupMath {
    static func add(_ a: Int64,_ b: Int64) throws -> Int64 {
        let (sum,overflow) = a.addingReportingOverflow(b); guard a>=0,b>=0,!overflow else { throw BackupFileError.invalid("Backup byte or file count overflow") }; return sum
    }
}
final class BackupDataReader {
    let db: BackupDatabase
    let schema: Int
    init(_ url: URL) throws {
        db = try BackupDatabase(url)
        schema = Int(try db.integer("PRAGMA user_version"))
        try RecordingSessionContinuity.checkAccounting(RoutineDatabase(handle:db.handle!))
        guard (6...MemoryStore.maximumSupportedSchemaVersion).contains(schema) else { throw BackupFileError.invalid("Unsupported backup database schema") }
        for name in ["memories","chat_sessions","chat_turns","chat_sources","semantic_vectors","semantic_passages","passage_manifests"] { try db.requireTable(name) }
        if schema>=13 {for name in ["routines","routine_runs"] {try db.requireTable(name)}}
        if schema>=29 {
            try db.requireTable("routine_run_originals")
            let connection=RoutineDatabase(handle:db.handle!)
            try SyncRowSnapshot.register(on:connection);try RoutineRunOriginalSchema.validate(connection)
            if schema>=30 {try SyncIncomingEntitySchema.validate(connection)}
            if schema>=31 {try SyncIncomingSourceErasureSchema.validate(connection)}
            let originals=RoutineRunOriginalStore(db:connection),row=try db.prepare("SELECT run_id FROM routine_run_originals NOT INDEXED ORDER BY rowid")
            defer {sqlite3_finalize(row)};var code=sqlite3_step(row)
            while code==SQLITE_ROW {guard try originals.read(db.text(row,0)) != nil else {throw BackupFileError.invalid("Archived run original is missing")};code=sqlite3_step(row)}
            guard code==SQLITE_DONE else {throw db.error("Cannot validate archived run originals")}
        }
        if schema>=15 {try db.requireTable("recap_sources")}
        if schema>=22 {try db.requireTable("entity_project_ignored")}
        if schema>=23 {try db.requireTable("pii_scan_records")}
        if schema>=26 {for table in ["historical_evidence_state","historical_evidence","historical_evidence_dependencies","historical_evidence_pins","text_observation_pins"] {try db.requireTable(table)}}
        if schema>=21 {for name in ["memory_entities","entity_aliases","entity_mentions","entity_index_state","entity_ignored"] {try db.requireTable(name)}}
        if schema>=19 {for name in ["visual_sources","visual_manifests","visual_vectors"] {try db.requireTable(name)}}
        guard try db.integer("SELECT COUNT(*) FROM memories NOT INDEXED WHERE length(payload)>\(MemoryStore.maximumRecordBytes)")==0 else { throw BackupFileError.invalid("A source payload exceeds the backup format's 128 MiB record bound") }
    }
    func close() { db.close() }
    func counts() throws -> (Int64,Int64,Int64) { (try db.integer("SELECT COUNT(*) FROM memories NOT INDEXED"),try db.integer("SELECT COUNT(*) FROM chat_sessions NOT INDEXED"),try db.integer("SELECT COUNT(*) FROM chat_turns NOT INDEXED")) }
    func forEachAsset(_ body:(String)throws->Void)throws {
        let tables=[("memories","payload",["imagePath","audioPath","videoPath"])]+(schema>=26 ? [("historical_evidence","paths",["image","audio","video"])]:[])
        for (table,column,keys) in tables {
            var cursor=Int64.min,first=true
            while true {
                try Task.checkCancellation()
                let expressions=keys.map {"json_extract(CAST("+column+" AS TEXT),'$."+$0+"')"}.joined(separator:",")
                let row=try db.prepare("SELECT rowid,"+expressions+" FROM "+table+" NOT INDEXED WHERE rowid"+(first ? ">=":">")+"? ORDER BY rowid LIMIT 128");defer {sqlite3_finalize(row)};sqlite3_bind_int64(row,1,cursor)
                var paths=[String](),last:Int64?,code=sqlite3_step(row)
                while code==SQLITE_ROW {last=sqlite3_column_int64(row,0);for index:Int32 in 1...3 where sqlite3_column_type(row,index) != SQLITE_NULL {let path=try db.text(row,index);try BackupMediaEntry.validateSourcePath(path);paths.append(path)};code=sqlite3_step(row)}
                guard code==SQLITE_DONE else {throw db.error("Cannot read archived source media")};guard let last else {break};cursor=last;first=false
                for path in paths {try Task.checkCancellation();try body(path)}
            }
        }
    }
    func validateHistoricalData(_ index:BackupManifestIndex)throws {
        guard schema>=26 else {return}
        let history=HistoricalEvidenceStore(database:RoutineDatabase(handle:db.handle!));try history.checkAccounting()
        let row=try db.prepare("SELECT handle FROM historical_evidence ORDER BY rowid");defer {sqlite3_finalize(row)};var code=sqlite3_step(row)
        while code==SQLITE_ROW {
            _=try history.read(db.text(row,0),verifyMedia:{_,manifests,paths in
                for manifest in manifests {guard let path=paths[manifest.role],let entry=try index.entry(for:path),entry.bytes==manifest.bytes,entry.sha256==manifest.sha256 else {throw BackupFileError.invalid("Archived original media differs from its exact manifest")}}
            });code=sqlite3_step(row)
        };guard code==SQLITE_DONE else {throw db.error("Cannot validate archived originals")}
    }
}

public enum LibraryBackup {
    static func quietSettings(_ settings: AppSettings) -> AppSettings {
        var result = settings
        result.captureOnLaunch = false; result.audioEnabled = false; result.systemAudioEnabled = false; result.apiEnabled = false
        result.meetings = .init()
        result.mcpConnections=[]
        result.clipboard.enabled=false
        result.entityAutomaticIndex = false;result.routinesEnabled = false;result.automaticMaintenance = false; result.ai.allowRemote = false; result.ai.provider = .evidence
        result.ai.endpoint = AIConfiguration().endpoint; result.search.provider = .apple; result.search.endpoint = SearchConfiguration().endpoint
        // Restored archives cannot select a machine-local model or start inference.
        // Verified derived vectors remain usable after explicit trusted setup.
        result.search.visual = VisualSearchConfiguration(); result.search.visual.automaticIndex = false
        result.whisperBinary = AppSettings().whisperBinary; result.whisperModel = AppSettings().whisperModel
        return result
    }
    private static func sourceSettings(_ tree: BackupFileTree) throws -> AppSettings {
        do { return try JSONDecoder().decode(AppSettings.self,from:tree.read("settings.json",limit:1_048_576)) }
        catch BackupFileError.missing { return AppSettings() }
    }
    @discardableResult public static func create(store: MemoryStore, destination: URL, maxAttempts: Int = 3,
                                                 progress: (LibraryBackupProgress) throws -> Void = { _ in }) throws -> LibraryBackupInfo {
        try createImpl(store:store,destination:destination,maxAttempts:maxAttempts,workspace:nil,progress:progress)
    }
    static func createForVaultMigration(store:MemoryStore,destination:URL,workspace:BackupWorkspace,progress:(LibraryBackupProgress) throws -> Void) throws -> LibraryBackupInfo {
        try createImpl(store:store,destination:destination,maxAttempts:3,workspace:workspace,progress:progress)
    }
    private static func createImpl(store:MemoryStore,destination:URL,maxAttempts:Int,workspace supplied:BackupWorkspace?,progress:(LibraryBackupProgress) throws -> Void) throws -> LibraryBackupInfo {
        guard (1...10).contains(maxAttempts), destination.isFileURL else { throw BackupFileError.invalid("Invalid backup destination or retry bound") }
        try BackupWorkspace.requireNewDestination(destination)
        _ = try BackupWorkspace.cleanupAbandoned()
        _ = try BackupWorkspace.cleanupAbandoned(in:destination.deletingLastPathComponent())
        let source = try BackupFileTree(root:store.root.standardizedFileURL.resolvingSymlinksInPath()), outputParent = try BackupFileTree(root:destination.deletingLastPathComponent())
        guard try !source.isAncestor(of:outputParent) else { throw BackupFileError.invalid("Save the backup outside its source library") }
        let scratch:BackupWorkspace
        if let supplied {scratch=supplied} else {scratch=try store.libraryWorkspace("oswind-backup-pins")}
        let output = try BackupWorkspace(in:destination.deletingLastPathComponent(),label:"oswind-backup-partial")
        defer { withExtendedLifetime(scratch) {} }
        let index = try BackupManifestIndex(scratch.url.appendingPathComponent("manifest-index.sqlite"))
        defer { index.close(); withExtendedLifetime(scratch) {} }
        try progress(LibraryBackupProgress(phase:"Preparing media"))
        let live = try BackupDataReader(store.root.appendingPathComponent("memory.sqlite")); defer { live.close() }
        try source.requireRootIdentity(at:store.root)
        var pinned: Int64 = 0
        try live.forEachAsset { path in
            let pending = try index.register(path)
            if !pending.pinned {
                do { _ = try source.pin(path,to:scratch.tree,as:pending.member); try index.markPinned(path); pinned = try BackupMath.add(pinned,1) }
                catch BackupFileError.missing { return }
                try progress(LibraryBackupProgress(phase:"Protecting media",completedItems:pinned))
            }
        }
        var completedAttempt = 0
        var completedGeneration:String?
        for attempt in 1...maxAttempts {
            // A deleted/recreated source can reuse a logical path. Pins from an
            // erased attempt must never become the next version's media.
            if attempt>1 {try index.discardPins {try scratch.tree.remove($0.member)}}
            try Task.checkCancellation(); try index.beginAttempt()
            let snapshot = scratch.url.appendingPathComponent("memory.sqlite")
            if attempt > 1 { try scratch.tree.remove("memory.sqlite") }
            try progress(LibraryBackupProgress(phase:"Snapshotting database",attempt:attempt))
            try source.requireRootIdentity(at:store.root)
            let generation=try store.withRoutineDatabase {try BackupErasureFence.current($0)}
            try SQLiteSnapshot.copy(source:store.root.appendingPathComponent("memory.sqlite"),to:snapshot) { state in
                try progress(LibraryBackupProgress(phase:"Snapshotting database",completedItems:Int64(state.copiedPages),totalItems:Int64(state.totalPages),attempt:attempt,unit:"pages"))
            }
            try source.requireRootIdentity(at:store.root)
            let reader = try BackupDataReader(snapshot)
            var missing = false
            do {
                try reader.forEachAsset { path in
                    let pending = try index.register(path); try index.markActive(path)
                    if !pending.pinned {
                        do { _ = try source.pin(path,to:scratch.tree,as:pending.member); try index.markPinned(path) }
                        catch BackupFileError.missing { missing = true }
                    }
                }
                reader.close()
            } catch { reader.close(); throw error }
            if try store.withRoutineDatabase({try BackupErasureFence.current($0)}) != generation {missing=true}
            if !missing { completedAttempt = attempt;completedGeneration=generation; break }
            try progress(LibraryBackupProgress(phase:"Retrying changed media",attempt:attempt))
        }
        guard completedAttempt > 0 else { throw BackupFileError.changed("Source history or referenced media kept changing; no partial backup was published") }
        let snapshot = try BackupDataReader(scratch.url.appendingPathComponent("memory.sqlite")); defer { snapshot.close() }
        let counts = try snapshot.counts(), total = try index.activeCount
        var files: Int64 = 0, copied: Int64 = 0
        try index.forEachActive { pending in
            try progress(LibraryBackupProgress(phase:"Copying media",completedItems:files,totalItems:total,copiedBytes:copied,attempt:completedAttempt))
            _ = try scratch.tree.pin(pending.member,to:output.tree,as:pending.member) { bytes in
                try progress(LibraryBackupProgress(phase:"Copying media",completedItems:files,totalItems:total,copiedBytes:try BackupMath.add(copied,bytes),attempt:completedAttempt))
            }
            let digest = try output.tree.digest(pending.member) { bytes in try progress(LibraryBackupProgress(phase:"Verifying media",completedItems:files,totalItems:total,copiedBytes:try BackupMath.add(copied,bytes),attempt:completedAttempt)) }
            try index.record(BackupMediaEntry(sourcePath:pending.sourcePath,member:pending.member,bytes:digest.bytes,sha256:digest.sha256))
            copied = try BackupMath.add(copied,digest.bytes); files = try BackupMath.add(files,1)
        }
        _ = try scratch.tree.pin("memory.sqlite",to:output.tree,as:"memory.sqlite") { bytes in try progress(LibraryBackupProgress(phase:"Copying database",copiedBytes:bytes,attempt:completedAttempt)) }
        let database = try output.tree.digest("memory.sqlite") { bytes in try progress(LibraryBackupProgress(phase:"Verifying database",copiedBytes:bytes,attempt:completedAttempt)) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try output.tree.write(encoder.encode(try sourceSettings(source)),as:"settings.json")
        let settings = try output.tree.digest("settings.json"), manifest = try index.write(to:output.tree)
        let info = LibraryBackupInfo(formatVersion:1,createdAt:try ISOTime.string(Date()),sourceSchema:snapshot.schema,memories:counts.0,conversations:counts.1,turns:counts.2,mediaFiles:total,payloadBytes:try BackupMath.add(BackupMath.add(database.bytes,settings.bytes),copied),encryption:"none")
        let header = LibraryBackupHeader(info:info,database:database,settings:settings,manifest:manifest); try header.validate()
        let headerData = try encoder.encode(header)
        try output.tree.write(headerData,as:"header.json")
        try progress(LibraryBackupProgress(phase:"Verifying package",completedItems:files,totalItems:total,copiedBytes:copied,attempt:completedAttempt))
        _ = try inspect(output.url,workspaceParent:scratch.url)
        try progress(LibraryBackupProgress(phase:"Publishing backup",completedItems:files,totalItems:total,copiedBytes:copied,attempt:completedAttempt))
        try source.requireRootIdentity(at:store.root)
        // The writer reservation closes the final check/rename race across SQL
        // connections. No callbacks or cancellation checks follow publication.
        try store.withRoutineDatabase {db in
            try db.execute("BEGIN IMMEDIATE");defer {try? db.execute("ROLLBACK")}
            try Task.checkCancellation()
            guard try BackupErasureFence.current(db)==completedGeneration else {throw BackupFileError.changed("Source history was erased during backup; retry before publishing")}
            try source.requireRootIdentity(at:store.root)
            try output.publish(as:destination)
        }
        var result = info; result.archiveFingerprint = BackupSHA256.hex(headerData)
        return result
    }
    public static func inspect(_ archive: URL,workspaceParent:URL?=nil,allowExternalWorkspace:Bool=false, progress: (LibraryBackupProgress) throws -> Void = { _ in }) throws -> LibraryBackupInfo {
        _ = try BackupWorkspace.cleanupAbandoned()
        let tree = try BackupFileTree(root:archive), headerData = try tree.read("header.json",limit:65536)
        let header = try JSONDecoder().decode(LibraryBackupHeader.self,from:headerData); try header.validate()
        let scratch = try VaultAccess.workspace(source:archive,label:"oswind-backup-inspect",parent:workspaceParent,allowExternalParent:allowExternalWorkspace), index = try BackupManifestIndex(scratch.url.appendingPathComponent("manifest-index.sqlite"))
        defer { index.close(); withExtendedLifetime(scratch) {} }
        try index.load(from:tree,expectedCount:header.info.mediaFiles,expectedDigest:header.manifest)
        guard try tree.digest("settings.json") == header.settings else { throw BackupFileError.invalid("Backup settings checksum differs") }
        _ = try JSONDecoder().decode(AppSettings.self,from:tree.read("settings.json",limit:1_048_576))
        _ = try tree.pin("memory.sqlite",to:scratch.tree,as:"memory.sqlite")
        guard try scratch.tree.digest("memory.sqlite") == header.database else { throw BackupFileError.invalid("Backup database checksum differs") }
        let reader = try BackupDataReader(scratch.url.appendingPathComponent("memory.sqlite")); defer { reader.close() }
        let counts = try reader.counts()
        guard reader.schema == header.info.sourceSchema, counts.0 == header.info.memories, counts.1 == header.info.conversations, counts.2 == header.info.turns else { throw BackupFileError.invalid("Backup database counts or schema differ") }
        try index.beginAttempt()
        try reader.forEachAsset { path in
            guard try index.entry(for:path,requireActive:false) != nil else { throw BackupFileError.invalid("Backup is missing referenced media") }
            try index.markActive(path)
        }
        guard try index.activeCount == header.info.mediaFiles else { throw BackupFileError.invalid("Backup contains unreferenced media") }
        var files: Int64 = 0
        try index.forEachActive { pending in
            guard let entry = try index.entry(for:pending.sourcePath), try tree.digest(entry.member) == BackupFileDigest(bytes:entry.bytes,sha256:entry.sha256) else { throw BackupFileError.invalid("Backup media checksum differs") }
            files = try BackupMath.add(files,1); try progress(LibraryBackupProgress(phase:"Verifying media",completedItems:files,totalItems:header.info.mediaFiles))
        }
        try reader.validateHistoricalData(index)
        let expectedBytes = try BackupMath.add(BackupMath.add(header.database.bytes,header.settings.bytes),index.activeBytes)
        guard expectedBytes == header.info.payloadBytes else { throw BackupFileError.invalid("Backup total bytes differ") }
        let allowed = Set(["header.json","media.ndjson","memory.sqlite","settings.json","media"])
        var hasMedia = false
        try tree.forEachEntry { name in guard allowed.contains(name) else { throw BackupFileError.invalid("Backup has an unexpected root member") }; if name == "media" { hasMedia = true } }
        if hasMedia {
            var found: Int64 = 0
            try tree.forEachEntry(in:"media") { name in guard try index.contains(member:"media/"+name) else { throw BackupFileError.invalid("Backup has unlisted media") }; found = try BackupMath.add(found,1) }
            guard found == header.info.mediaFiles else { throw BackupFileError.invalid("Backup media membership differs") }
        } else { guard header.info.mediaFiles == 0 else { throw BackupFileError.invalid("Backup media directory is absent") } }
        var result = header.info; result.archiveFingerprint = BackupSHA256.hex(headerData)
        return result
    }
}

public enum BackupWorkspaceCleanup {
    @discardableResult public static func run(in directory: URL = FileManager.default.temporaryDirectory) throws -> Int {
        try BackupWorkspace.cleanupAbandoned(in:directory)
    }
}
