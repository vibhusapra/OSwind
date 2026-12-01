import Foundation
import CSQLite

private final class RestoreContentIndex {
    let db: BackupDatabase
    init(_ url: URL) throws {
        db = try BackupDatabase(url,createPrivate:true)
        try db.execute("CREATE TABLE sources(id TEXT PRIMARY KEY,hash TEXT NOT NULL); BEGIN IMMEDIATE;")
    }
    func close() { db.close() }
    func record(_ memory: Memory) throws {
        let statement = try db.prepare("INSERT INTO sources(id,hash) VALUES(?,?)"); defer { sqlite3_finalize(statement) }
        db.bind(statement,1,memory.id); db.bind(statement,2,memory.contentHash)
        guard sqlite3_step(statement)==SQLITE_DONE else { throw BackupFileError.invalid("Duplicate restored source identifier") }
    }
    func hash(_ id: String) throws -> String {
        let statement = try db.prepare("SELECT hash FROM sources WHERE id=?"); defer { sqlite3_finalize(statement) }; db.bind(statement,1,id)
        guard sqlite3_step(statement)==SQLITE_ROW else { throw BackupFileError.invalid("Restored vector references a missing source") }; return try db.text(statement,0)
    }
}
private final class RestoreRows {
    let source: BackupDataReader
    let destination: MemoryStore
    let index: BackupManifestIndex
    let hashes: RestoreContentIndex
    var lastMemory: Memory?
    var lastRanges = [PassageRange]()
    var discardedVisualIndexes:Int64=0
    init(source: BackupDataReader, destination: MemoryStore, index: BackupManifestIndex, hashes: RestoreContentIndex) { self.source = source; self.destination = destination; self.index = index; self.hashes = hashes }
    func mappedPath(_ path: String?) throws -> String? {
        guard let path else { return nil }
        guard let entry = try index.entry(for:path) else { throw BackupFileError.invalid("Restored source references missing media") }
        let prefix = path.split(separator:"/")[0], extensionPart = (path as NSString).pathExtension
        let suffix = !extensionPart.isEmpty && extensionPart.count<=12 && extensionPart.utf8.allSatisfy({(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)}) ? "."+extensionPart : ""
        return String(prefix)+"/restored-"+entry.member.dropFirst(6)+suffix
    }
    func optionalText(_ row: OpaquePointer,_ column: Int32) throws -> String? { sqlite3_column_type(row,column)==SQLITE_NULL ? nil : try source.db.text(row,column) }
    func number(_ row: OpaquePointer,_ column: Int32) throws -> Double {
        let kind = sqlite3_column_type(row,column), value = sqlite3_column_double(row,column)
        guard (kind==SQLITE_FLOAT || kind==SQLITE_INTEGER) && value.isFinite else { throw BackupFileError.invalid("Invalid numeric backup field") }; return value
    }
    func integer(_ row: OpaquePointer,_ column: Int32) throws -> Int64 {
        guard sqlite3_column_type(row,column)==SQLITE_INTEGER else { throw BackupFileError.invalid("Invalid integer backup field") }; return sqlite3_column_int64(row,column)
    }
    func payload(_ row: OpaquePointer,_ column: Int32) throws -> Data {
        let count = Int(sqlite3_column_bytes(row,column))
        guard count>0, count<=MemoryStore.maximumRecordBytes, let bytes = sqlite3_column_blob(row,column) else { throw BackupFileError.invalid("Invalid or oversized backup payload") }
        return Data(bytes:bytes,count:count)
    }
    func vector(_ row: OpaquePointer,_ column: Int32, dimension: Int? = nil) throws -> [Float] {
        let bytes = Int(sqlite3_column_bytes(row,column)), count = bytes/4
        guard sqlite3_column_type(row,column)==SQLITE_BLOB, bytes>0, bytes%4==0, count<=8192, dimension.map({$0==count}) ?? true, let pointer = sqlite3_column_blob(row,column) else { throw BackupFileError.invalid("Invalid restored vector shape") }
        let result = Array(UnsafeBufferPointer(start:pointer.assumingMemoryBound(to:Float.self),count:count))
        guard result.allSatisfy(\.isFinite) else { throw BackupFileError.invalid("Invalid restored vector values") }; return result
    }
    func rows(_ table: String, columns: String, _ body: (OpaquePointer) throws -> Void) throws -> Int64 {
        let allowed = ["memories","semantic_vectors","semantic_passages","passage_manifests","chat_sessions","chat_turns","chat_sources","routines","routine_runs","routine_run_originals","visual_manifests","memory_entities","entity_aliases","entity_mentions","entity_ignored","entity_project_ignored","pii_scan_records"]
        guard allowed.contains(table) else { throw BackupFileError.invalid("Unsupported restore table") }
        let statement = try source.db.prepare("SELECT \(columns) FROM \(table) NOT INDEXED ORDER BY rowid"); defer { sqlite3_finalize(statement) }
        var count: Int64 = 0, status = sqlite3_step(statement)
        while status==SQLITE_ROW { try Task.checkCancellation(); try body(statement); count = try BackupMath.add(count,1); status = sqlite3_step(statement) }
        guard status==SQLITE_DONE else { try Task.checkCancellation(); throw source.db.error("Cannot read backup data rows") }; return count
    }
    func cachedMemory(_ id: String) throws -> Memory {
        if let lastMemory, lastMemory.id==id { return lastMemory }
        guard let memory = try destination.get(id) else { throw BackupFileError.invalid("Backup references a missing source") }
        lastMemory = memory; lastRanges = SemanticPassagePlan.make(memory).map(\.range); return memory
    }
    func memories(_ progress: (Int64) throws -> Void) throws -> Int64 {
        var count: Int64 = 0
        return try rows("memories",columns:"id,timestamp,kind,app,title,url,text,favorite,payload,embedding,embedding_model") { row in
            var memory = try JSONDecoder().decode(Memory.self,from:self.payload(row,8))
            guard !memory.id.isEmpty, memory.id.count<200, memory.text.count<=1_000_000,
                  memory.id == (try self.source.db.text(row,0)), memory.timestamp.timeIntervalSince1970 == (try self.number(row,1)), memory.kind.rawValue == (try self.source.db.text(row,2)),
                  memory.app == (try self.source.db.text(row,3)), memory.title == (try self.source.db.text(row,4)), memory.url == (try self.optionalText(row,5)), memory.text == (try self.source.db.text(row,6)),
                  (try self.integer(row,7)) == (memory.favorite ? 1 : 0), memory.embeddingModel == (try self.optionalText(row,10)) else { throw BackupFileError.invalid("Source payload and database metadata differ") }
            memory.imagePath = try self.mappedPath(memory.imagePath); memory.audioPath = try self.mappedPath(memory.audioPath);memory.videoPath=try self.mappedPath(memory.videoPath)
            memory.embedding = sqlite3_column_type(row,9)==SQLITE_NULL ? nil : try self.vector(row,9)
            try self.hashes.record(memory); try self.destination.insertRestoringRecap(memory)
            count = try BackupMath.add(count,1); if count%64==0 { try progress(count) }
        }
    }
    func copy(_ table: String, columns: [String], into handle: OpaquePointer,
              validate: (OpaquePointer) throws -> Void, afterBind: (OpaquePointer,OpaquePointer) throws -> Void = {_,_ in}, progress: (Int64) throws -> Void = { _ in }) throws -> Int64 {
        let list = columns.joined(separator:","), sql = "INSERT INTO \(table)(\(list)) VALUES("+Array(repeating:"?",count:columns.count).joined(separator:",")+")"
        var insert: OpaquePointer?
        guard sqlite3_prepare_v2(handle,sql,-1,&insert,nil)==SQLITE_OK else { throw OSwindError.database("Cannot prepare trusted restore table") }; defer { sqlite3_finalize(insert) }
        var count: Int64 = 0
        return try rows(table,columns:list) { row in
            try validate(row); sqlite3_reset(insert); sqlite3_clear_bindings(insert)
            for column in columns.indices { guard sqlite3_bind_value(insert,Int32(column+1),sqlite3_column_value(row,Int32(column)))==SQLITE_OK else { throw OSwindError.database("Cannot bind restored data") } }
            try afterBind(row,insert!)
            guard sqlite3_step(insert)==SQLITE_DONE else { throw BackupFileError.invalid("Backup data violates the current library schema") }
            count = try BackupMath.add(count,1); if count%64==0 { try progress(count) }
        }
    }
    func restoreVisualIndexes(into handle:OpaquePointer) throws {
        guard source.schema>=19 else {return}
        let destinationDB=RoutineDatabase(handle:handle)
        _ = try rows("visual_manifests",columns:"memory_id,model,processor,source_revision,media_sha,media_bytes,dimension") { row in
            let id=try self.source.db.text(row,0),model=try self.source.db.text(row,1),processor=try self.source.db.text(row,2),revision=try self.source.db.text(row,3),sha=try self.source.db.text(row,4),bytes=try self.integer(row,5),dimension=try self.integer(row,6)
            guard !model.isEmpty,model.utf8.count<=512,!model.utf8.contains(0),(1...8192).contains(dimension),bytes>=0 else {throw BackupFileError.invalid("Invalid visual model manifest")}
            let original=try self.source.db.prepare("SELECT payload FROM memories NOT INDEXED WHERE id=?");defer {sqlite3_finalize(original)};self.source.db.bind(original,1,id)
            guard sqlite3_step(original)==SQLITE_ROW else {throw BackupFileError.invalid("Visual index references missing source")}
            let originalMemory=try JSONDecoder().decode(Memory.self,from:self.payload(original,0))
            // Derived indexes can legitimately be stale after an independent
            // media replacement. Preserve history and explicitly count rebuilds.
            guard processor==VisualSourcePlan.preprocessingID,let oldPlan=try? VisualSourcePlan.make(originalMemory),oldPlan.revision==revision,
                  let media=try self.index.entry(for:oldPlan.path),media.sha256==sha,media.bytes==bytes else {
                self.discardedVisualIndexes=try BackupMath.add(self.discardedVisualIndexes,1);return
            }
            let restored=try self.cachedMemory(id)
            guard let newPlan=try VisualSourcePlan.make(restored),newPlan.points==oldPlan.points else {throw BackupFileError.invalid("Restored visual frame plan differs")}
            let vectors=try self.source.db.prepare("SELECT ordinal,frame_time,decoded_time,revision,vector FROM visual_vectors NOT INDEXED WHERE memory_id=? AND model=? AND processor=? ORDER BY ordinal")
            defer {sqlite3_finalize(vectors)}
            for (index,value) in [id,model,processor].enumerated() {self.source.db.bind(vectors,Int32(index+1),value)}
            var records=[VisualFrameVector](),code=sqlite3_step(vectors)
            while code==SQLITE_ROW {
                try Task.checkCancellation();let ordinal=try self.integer(vectors,0)
                guard ordinal==records.count,ordinal<oldPlan.points.count else {throw BackupFileError.invalid("Incomplete visual frame index")}
                let point=oldPlan.points[Int(ordinal)],time=sqlite3_column_type(vectors,1)==SQLITE_NULL ? nil:try self.number(vectors,1),decoded=sqlite3_column_type(vectors,2)==SQLITE_NULL ? nil:try self.number(vectors,2)
                guard time==point.time,(time==nil ? decoded==nil:(decoded.map {$0>=0 && abs($0-(time ?? 0))<=0.1} ?? false)),
                      try self.source.db.text(vectors,3)==oldPlan.vectorRevision(mediaSHA256:sha,modelID:model,point:point,preprocessingID:processor)
                else {throw BackupFileError.invalid("Visual frame identity or timing differs")}
                let vector=try self.vector(vectors,4,dimension:Int(dimension));guard CosineScorer(vector) != nil else {throw BackupFileError.invalid("Invalid visual embedding")}
                records.append(VisualFrameVector(point:point,decodedTime:decoded,vector:vector));code=sqlite3_step(vectors)
            }
            guard code==SQLITE_DONE,records.count==oldPlan.points.count else {throw BackupFileError.invalid("Visual frame index is incomplete")}
            let manifest=try destinationDB.statement("INSERT INTO visual_manifests(memory_id,model,processor,source_revision,media_sha,media_bytes,dimension) VALUES(?,?,?,?,?,?,?)")
            defer {sqlite3_finalize(manifest)}
            for (index,value) in [id,model,processor,newPlan.revision,sha].enumerated() {destinationDB.bind(manifest,Int32(index+1),value)}
            sqlite3_bind_int64(manifest,6,bytes);sqlite3_bind_int64(manifest,7,dimension);try destinationDB.done(manifest)
            let insert=try destinationDB.statement("INSERT INTO visual_vectors(memory_id,model,processor,ordinal,frame_time,decoded_time,revision,vector) VALUES(?,?,?,?,?,?,?,?)")
            defer {sqlite3_finalize(insert)}
            for record in records {
                sqlite3_reset(insert);sqlite3_clear_bindings(insert)
                destinationDB.bind(insert,1,id);destinationDB.bind(insert,2,model);destinationDB.bind(insert,3,processor);sqlite3_bind_int(insert,4,Int32(record.point.ordinal))
                if let time=record.point.time {sqlite3_bind_double(insert,5,time)} else {sqlite3_bind_null(insert,5)}
                if let time=record.decodedTime {sqlite3_bind_double(insert,6,time)} else {sqlite3_bind_null(insert,6)}
                destinationDB.bind(insert,7,try newPlan.vectorRevision(mediaSHA256:sha,modelID:model,point:record.point))
                _ = record.vector.withUnsafeBytes {sqlite3_bind_blob(insert,8,$0.baseAddress,Int32($0.count),destinationDB.transient)};try destinationDB.done(insert)
            }
        }
    }
    func restoreEntities(into handle:OpaquePointer)throws {
        guard source.schema>=21 else {return}
        _ = try copy("memory_entities",columns:["id","kind","name","detail","curated","created"],into:handle,validate:{row in
            try Integration.validateEntityID(self.source.db.text(row,0))
            guard EntityKind(rawValue:try self.source.db.text(row,1)) != nil else {throw BackupFileError.invalid("Invalid entity kind")}
            let name=try self.source.db.text(row,2),detail=try self.source.db.text(row,3),curated=try self.integer(row,4)
            guard try EntityLabel.clean(name)==name,detail.utf8.count<=8000,[0,1].contains(curated) else {throw BackupFileError.invalid("Invalid entity definition")}
            _ = try self.number(row,5)
        })
        _ = try copy("entity_aliases",columns:["entity_id","kind","key","label"],into:handle,validate:{row in
            let id=try self.source.db.text(row,0),kind=try self.source.db.text(row,1),key=try self.source.db.text(row,2),label=try self.source.db.text(row,3)
            let metadata=try self.destination.withRoutineDatabase {db in (definition:try db.entityDefinition(id),aliases:try db.entityAliases(id).count)}
            guard metadata.definition.kind.rawValue==kind,try EntityLabel.clean(label)==label,EntityLabel.key(label)==key else {throw BackupFileError.invalid("Invalid entity alias")}
            guard metadata.aliases<32 else {throw BackupFileError.invalid("Too many entity aliases")}
        })
        _ = try copy("entity_mentions",columns:["memory_id","entity_id","origin","revision","start","length","surface","method"],into:handle,validate:{row in
            let memory=try self.cachedMemory(self.source.db.text(row,0)),id=try self.source.db.text(row,1),origin=try self.source.db.text(row,2),revision=try self.source.db.text(row,3),start=try self.integer(row,4),length=try self.integer(row,5),surface=try self.source.db.text(row,6),method=try self.source.db.text(row,7)
            _ = try self.destination.withRoutineDatabase {try $0.entityDefinition(id)}
            guard revision==memory.entityRevision else {throw BackupFileError.invalid("Entity mention references a changed source")}
            if origin=="manual" {guard start == -1,length==0,surface.isEmpty,method=="manual" else {throw BackupFileError.invalid("Invalid manual entity link")}}
            else {guard origin=="automatic",["apple-nameType","project-alias"].contains(method),start>=0,length>0,length<=2048,start<=Int64(Int.max)-length,PassageRange(start:Int(start),length:Int(length)).text(in:memory.text)==surface else {throw BackupFileError.invalid("Invalid entity source span")}}
        })
        _ = try copy("entity_ignored",columns:["memory_id","kind","key"],into:handle,validate:{row in
            _ = try self.cachedMemory(self.source.db.text(row,0));let key=try self.source.db.text(row,2)
            guard EntityKind(rawValue:try self.source.db.text(row,1)) != nil,!key.isEmpty,key.utf8.count<=720,!key.unicodeScalars.contains(where:{$0.properties.generalCategory == .control}),EntityLabel.key(key)==key else {throw BackupFileError.invalid("Invalid rejected entity label")}
        })
        if source.schema>=22 {
            _ = try copy("entity_project_ignored",columns:["memory_id","entity_id"],into:handle,validate:{row in
                _ = try self.cachedMemory(self.source.db.text(row,0));let id=try self.source.db.text(row,1)
                guard try self.destination.withRoutineDatabase({try $0.entityKind(id)}) == .project else {throw BackupFileError.invalid("Rejected project references another entity kind")}
            })
        }
        try destination.withRoutineDatabase {try $0.execute(EntitySchema.migrateProjectRejections)}
        // Index completion is derived and is rebuilt under this machine's NLP
        // version and fresh project-rule revision. Curated metadata is retained.
        try destination.withRoutineDatabase {db in
            let rows=try db.statement("SELECT id,name FROM memory_entities");defer {sqlite3_finalize(rows)};var code=sqlite3_step(rows)
            while code==SQLITE_ROW {let id=db.text(rows,0),name=db.text(rows,1);guard try db.entityAliases(id).contains(where:{EntityLabel.key($0)==EntityLabel.key(name)}) else {throw BackupFileError.invalid("Entity has no canonical alias")};code=sqlite3_step(rows)}
            guard code==SQLITE_DONE else {throw db.error()}
        }
    }
    func restorePIIScanRecords(into handle:OpaquePointer) throws {
        guard source.schema>=23 else {return}
        _ = try copy("pii_scan_records",columns:["memory_id","content_sha256","is_current","receipt"],into:handle,validate:{row in
            let id=try self.source.db.text(row,0),digest=try self.source.db.text(row,1),flag=try self.integer(row,2)
            guard !id.isEmpty,id.count<200,digest.utf8.count==64,digest.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),[0,1].contains(flag),sqlite3_column_bytes(row,3)>0,sqlite3_column_bytes(row,3)<=8192 else {throw BackupFileError.invalid("Invalid PII import-check record bounds")}
            _ = try self.cachedMemory(id)
        },afterBind:{row,insert in
            // A backup carries a historical library record, not a fresh scan.
            // Only a supported record matching the restored text stays current.
            let bytes=try self.payload(row,3),id=try self.source.db.text(row,0),digest=try self.source.db.text(row,1)
            let memory=try self.cachedMemory(id)
            var current=false
            if try self.integer(row,2)==1,let record=try? JSONDecoder().decode(PIIScanRecord.self,from:bytes),record.valid,record.contentSHA256==digest,
               let actual=try? PIIScanContent.digest(memory),actual==digest {current=true}
            guard sqlite3_bind_int(insert,3,current ? 1:0)==SQLITE_OK else {throw OSwindError.database("Cannot restore PII check validity")}
        })
    }
    func restoreHistoricalData(into handle:OpaquePointer)throws {
        guard source.schema>=26 else {return}
        let old=HistoricalEvidenceStore(database:RoutineDatabase(handle:source.db.handle!)),target=HistoricalEvidenceStore(database:RoutineDatabase(handle:handle))
        try old.checkAccounting()
        let budget=try source.db.integer("SELECT budget FROM historical_evidence_state WHERE singleton=1")
        guard (1...HistoricalEvidenceStore.maximumBudget).contains(budget) else {throw BackupFileError.invalid("Invalid historical archive budget")}
        try target.database.execute("UPDATE historical_evidence_state SET budget=\(max(budget,HistoricalEvidenceStore.defaultBudget)) WHERE singleton=1 AND used_bytes=0")
        func restoreNode(_ id:String,visiting:inout Set<String>,remaining:inout Int)throws->HistoricalEvidence {
            if try target.row(id) != nil {return try target.read(id,verifyMedia:{_,_,_ in})}
            guard remaining>0,visiting.count<32,visiting.insert(id).inserted else {throw BackupFileError.invalid("Historical restore graph exceeds its bound")};remaining-=1;defer {visiting.remove(id)}
            let value=try old.read(id,verifyMedia:{_,manifests,paths in
                for manifest in manifests {guard let path=paths[manifest.role],let entry=try self.index.entry(for:path),entry.bytes==manifest.bytes,entry.sha256==manifest.sha256 else {throw BackupFileError.invalid("Historical media manifest differs from verified archive bytes")}}
            })
            guard let metadata=try old.row(id) else {throw BackupFileError.invalid("Historical archive row disappeared")}
            let parentIDs=try JSONDecoder().decode([String].self,from:metadata.parents)
            var parents=[HistoricalEvidence]();for parent in parentIDs {parents.append(try restoreNode(parent,visiting:&visiting,remaining:&remaining))}
            var paths=[SyncMediaRole:String]();for (role,path) in try HistoricalEvidenceStore.paths(metadata.paths) {paths[role]=try mappedPath(path)}
            try target.insert(handle:id,source:value.sourceID,record:value.record,paths:paths,parents:parents)
            // Every target media file was copied and hashed before this private,
            // unpublished restore transaction; the archive manifest was matched
            // to the immutable original above. No enrollment authority is copied.
            return try target.read(id,verifyMedia:{_,_,_ in})
        }
        let row=try source.db.prepare("SELECT handle FROM historical_evidence ORDER BY rowid");defer {sqlite3_finalize(row)};var code=sqlite3_step(row)
        while code==SQLITE_ROW {var visiting=Set<String>(),remaining=512;_=try restoreNode(source.db.text(row,0),visiting:&visiting,remaining:&remaining);code=sqlite3_step(row)}
        guard code==SQLITE_DONE else {throw source.db.error("Cannot restore historical evidence")};try target.checkAccounting()
    }
    func restoreEvidencePins(into handle:OpaquePointer)throws {
        guard source.schema>=26 else {return}
        let db=RoutineDatabase(handle:handle),rows=try source.db.prepare("SELECT memory_id FROM text_observation_pins ORDER BY memory_id COLLATE BINARY");defer {sqlite3_finalize(rows)};var code=sqlite3_step(rows)
        while code==SQLITE_ROW {
            let id=try source.db.text(rows,0);_=try cachedMemory(id)
            let row=try db.statement("INSERT OR IGNORE INTO text_observation_pins VALUES(?)");defer {sqlite3_finalize(row)};db.bind(row,1,id);try db.done(row);code=sqlite3_step(rows)
        };guard code==SQLITE_DONE else {throw source.db.error("Cannot restore evidence pins")}
        let bindings=try source.db.prepare("SELECT memory_id,handle FROM historical_evidence_pins ORDER BY memory_id COLLATE BINARY");defer {sqlite3_finalize(bindings)};code=sqlite3_step(bindings)
        while code==SQLITE_ROW {
            let id=try source.db.text(bindings,0),original=try source.db.text(bindings,1)
            _=try HistoricalEvidenceStore(database:db).read(original,sourceID:id,verifyMedia:{_,_,_ in})
            let row=try db.statement("INSERT INTO historical_evidence_pins VALUES(?,?)");defer {sqlite3_finalize(row)};db.bind(row,1,id);db.bind(row,2,original);try db.done(row);code=sqlite3_step(bindings)
        };guard code==SQLITE_DONE else {throw source.db.error("Cannot restore historical pins")}
    }
    func restoreRecordingSessionContinuity()throws {
        let db=RoutineDatabase(handle:source.db.handle!)
        try RecordingSessionContinuity.checkAccounting(db)
        let hasPublic=try RecordingSessionContinuity.available(db)
        let session=RecordingRelationshipIndexes.sessionID("m")
        // One canonical scan, bounded batches and no trust in archive indexes.
        // Keeping the read cursor avoids repeatedly sorting an audio archive.
        let rows=try db.statement("SELECT m.id,\(session) FROM memories m NOT INDEXED WHERE m.kind='audio' AND length(CAST(\(session) AS BLOB)) BETWEEN 1 AND 32768");defer {sqlite3_finalize(rows)}
        var publicCount:Int64=0,code=sqlite3_step(rows)
        while true {
            try Task.checkCancellation()
            var batch=[(id:String,session:String)]()
            while code==SQLITE_ROW && batch.count<256 {batch.append((db.text(rows,0),db.text(rows,1)));code=sqlite3_step(rows)}
            guard code==SQLITE_ROW || code==SQLITE_DONE else {throw db.error()}
            if batch.isEmpty {break}
            let saved=try RecordingSessionContinuity.tokens(batch,db:db)
            publicCount+=Int64(saved.count)
            let legacy=try SyncVersionStore.existingPublicSessionBindings(batch.filter {saved[Data($0.id.utf8)]==nil},db:db)
            for source in batch {
                try Task.checkCancellation()
                if let token=saved[Data(source.id.utf8)] ?? legacy[Data(source.id.utf8)] {
                    let memory=try cachedMemory(source.id)
                    guard memory.kind == .audio,memory.audioSessionID.map({Data($0.utf8)})==Data(source.session.utf8) else {throw BackupFileError.invalid("Restored public recording session differs from native source")}
                    try destination.withRoutineDatabase {try RecordingSessionContinuity.retain($0,memory:memory,token:token)}
                }
            }
            if code==SQLITE_DONE {break}
        }
        if hasPublic {guard try publicCount==db.eraseCount("SELECT COUNT(*) FROM recording_session_continuity") else {throw BackupFileError.invalid("Backup recording session continuity references missing or changed audio")}}
        try destination.withRoutineDatabase {try RecordingSessionContinuity.checkAccounting($0)}
    }
    func restore(into handle: OpaquePointer, progress: (LibraryBackupProgress) throws -> Void) throws {
        _ = try memories { try progress(LibraryBackupProgress(phase:"Restoring sources",completedItems:$0,unit:"records")) }
        try restoreRecordingSessionContinuity()
        try restoreHistoricalData(into:handle)
        try destination.rebuildRecapLinks()
        try restoreVisualIndexes(into:handle)
        try restoreEntities(into:handle)
        try restorePIIScanRecords(into:handle)
        _ = try copy("semantic_vectors",columns:["memory_id","model","dimension","vector","content_hash"],into:handle,validate:{ row in
            let id = try self.source.db.text(row,0), hash = try self.source.db.text(row,4), dimension = try self.integer(row,2)
            guard (1...8192).contains(dimension), hash == (try self.hashes.hash(id)) else { throw BackupFileError.invalid("Restored vector source hash differs") }
            _ = try self.vector(row,3,dimension:Int(dimension)); _ = try self.source.db.text(row,1)
        },progress:{ try progress(LibraryBackupProgress(phase:"Restoring search vectors",completedItems:$0,unit:"vectors")) })
        _ = try copy("semantic_passages",columns:["memory_id","model","ordinal","start","length","dimension","vector"],into:handle,validate:{ row in
            let id = try self.source.db.text(row,0), model = try self.source.db.text(row,1), ordinal = try self.integer(row,2), start = try self.integer(row,3), length = try self.integer(row,4), dimension = try self.integer(row,5)
            _ = try self.cachedMemory(id)
            guard ordinal>0, ordinal<=self.lastRanges.count, (1...8192).contains(dimension), start>=0,length>0,
                  self.lastRanges[Int(ordinal)-1]==PassageRange(start:Int(start),length:Int(length)) else { throw BackupFileError.invalid("Restored passage range differs from its source") }
            _ = try self.vector(row,6,dimension:Int(dimension))
            var base: OpaquePointer?
            let sql = "SELECT length(COALESCE(v.vector,CASE WHEN m.embedding_model=? THEN m.embedding END))/4 FROM memories m LEFT JOIN semantic_vectors v ON v.memory_id=m.id AND v.model=? WHERE m.id=?"
            guard sqlite3_prepare_v2(handle,sql,-1,&base,nil)==SQLITE_OK else { throw OSwindError.database("Cannot check passage source vector") }; defer { sqlite3_finalize(base) }
            let transient = unsafeBitCast(-1,to:sqlite3_destructor_type.self)
            for (i,value) in [model,model,id].enumerated() { sqlite3_bind_text64(base,Int32(i+1),value,UInt64(value.utf8.count),transient,UInt8(SQLITE_UTF8)) }
            guard sqlite3_step(base)==SQLITE_ROW, sqlite3_column_int64(base,0)==dimension else { throw BackupFileError.invalid("Restored passage lacks a compatible base vector") }
        })
        _ = try copy("passage_manifests",columns:["memory_id","model","content_hash","version","count"],into:handle,validate:{ row in
            let id = try self.source.db.text(row,0), model = try self.source.db.text(row,1), hash = try self.source.db.text(row,2), version = try self.integer(row,3), count = try self.integer(row,4)
            _ = try self.cachedMemory(id)
            guard version==SemanticPassagePlan.version, count==self.lastRanges.count, hash == (try self.hashes.hash(id)) else { throw BackupFileError.invalid("Unsupported or incomplete restored passage manifest") }
            var statement: OpaquePointer?; guard sqlite3_prepare_v2(handle,"SELECT COUNT(*) FROM semantic_passages WHERE memory_id=? AND model=?",-1,&statement,nil)==SQLITE_OK else { throw OSwindError.database("Cannot inspect restored passages") }; defer { sqlite3_finalize(statement) }
            let transient = unsafeBitCast(-1,to:sqlite3_destructor_type.self); sqlite3_bind_text64(statement,1,id,UInt64(id.utf8.count),transient,UInt8(SQLITE_UTF8)); sqlite3_bind_text64(statement,2,model,UInt64(model.utf8.count),transient,UInt8(SQLITE_UTF8))
            guard sqlite3_step(statement)==SQLITE_ROW, sqlite3_column_int64(statement,0)==count else { throw BackupFileError.invalid("Restored passage count differs") }
        })
        _ = try copy("chat_sessions",columns:["id","title","created","updated"],into:handle,validate:{ row in
            for column: Int32 in [0,1] { _ = try self.source.db.text(row,column) }; _ = try self.number(row,2); _ = try self.number(row,3)
        })
        _ = try copy("chat_turns",columns:["id","session_id","timestamp","payload"],into:handle,validate:{ row in
            _ = try self.source.db.text(row,0); _ = try self.source.db.text(row,1); _ = try self.number(row,2)
            let payload = try JSONDecoder().decode(ChatPayload.self,from:self.payload(row,3))
            guard !payload.question.isEmpty, payload.question.count<=8000, payload.text.count<=100000,payload.duration.isFinite else { throw BackupFileError.invalid("Invalid restored conversation payload") }
        })
        let citationColumns=["turn_id","memory_id","ordinal","score","match","passage_start","passage_length"]+(source.schema>=26 ? ["owner_id","historical_handle"]:[])
        _ = try copy("chat_sources",columns:citationColumns,into:handle,validate:{row in
            _=try self.source.db.text(row,0);let ordinal=try self.integer(row,2),memory:Memory
            if self.source.schema>=26,sqlite3_column_type(row,8) != SQLITE_NULL {
                guard sqlite3_column_type(row,1)==SQLITE_NULL else {throw BackupFileError.invalid("Historical citation cannot name mutable current text")}
                let owner=try self.source.db.text(row,7),original=try self.source.db.text(row,8)
                memory=try HistoricalEvidenceStore(database:RoutineDatabase(handle:handle)).read(original,sourceID:owner,verifyMedia:{_,_,_ in}).memory
            }else {
                if self.source.schema>=26 {guard sqlite3_column_type(row,7)==SQLITE_NULL else {throw BackupFileError.invalid("Ordinary citation owner differs")}}
                memory=try self.cachedMemory(self.source.db.text(row,1))
            }
            guard (0..<60).contains(ordinal) else {throw BackupFileError.invalid("Invalid restored source ordinal")};_=try self.number(row,3);_=try self.source.db.text(row,4)
            let startNull=sqlite3_column_type(row,5)==SQLITE_NULL,lengthNull=sqlite3_column_type(row,6)==SQLITE_NULL;guard startNull==lengthNull else {throw BackupFileError.invalid("Incomplete restored evidence anchor")}
            if !startNull {let start=try self.integer(row,5),length=try self.integer(row,6);guard start>=0,length>0,PassageRange(start:Int(start),length:Int(length)).text(in:memory.text) != nil else {throw BackupFileError.invalid("Invalid restored evidence anchor")}}
        },progress:{try progress(LibraryBackupProgress(phase:"Restoring conversations",completedItems:$0,unit:"sources"))})
        try restoreEvidencePins(into:handle)
        if source.schema>=13 {
            var routineCount=0
            _ = try copy("routines",columns:["id","revision","enabled","next_due","payload"],into:handle,validate:{ row in
                let id=try self.source.db.text(row,0),revision=try self.integer(row,1),enabled=try self.integer(row,2)
                routineCount += 1;guard routineCount<=100 else {throw BackupFileError.invalid("Backup has more than 100 routines")}
                let data=try self.payload(row,4);guard data.count<=32768 else {throw BackupFileError.invalid("Routine payload exceeds 32 KiB")}
                let definition=try JSONDecoder().decode(RoutineDefinition.self,from:data);_ = try definition.validated()
                guard id==definition.id,revision>0,revision<Int64.max,enabled==(definition.enabled ? 1:0) else {throw BackupFileError.invalid("Invalid restored routine definition")}
                try RoutineDefinition.validateDate(Date(timeIntervalSince1970:self.number(row,3)))
            })
            _ = try copy("routine_runs",columns:["id","routine_id","revision","scheduled_at","started","finished","trigger","status","chat_id","message","scope"],into:handle,validate:{ row in
                for column:Int32 in [0,1] {let value=try self.source.db.text(row,column);guard !value.isEmpty,value.utf8.count<=128 else {throw BackupFileError.invalid("Invalid routine run identifier")}}
                guard try self.integer(row,2)>0,RoutineTrigger(rawValue:try self.source.db.text(row,6)) != nil,RoutineRunStatus(rawValue:try self.source.db.text(row,7)) != nil else {throw BackupFileError.invalid("Invalid routine run state")}
                for column:Int32 in [3,4] {try RoutineDefinition.validateDate(Date(timeIntervalSince1970:self.number(row,column)))}
                if sqlite3_column_type(row,5) != SQLITE_NULL {_ = try self.number(row,5)}
                if let message=try self.optionalText(row,9) {guard message.utf8.count<=2000 else {throw BackupFileError.invalid("Oversized routine message")}}
                let data=try self.payload(row,10);guard data.count<=32768 else {throw BackupFileError.invalid("Routine scope exceeds 32 KiB")}
                let scope=try JSONDecoder().decode(SearchFilter.self,from:data)
                guard scope.query.isEmpty,let start=scope.start,let end=scope.end,start<=end else {throw BackupFileError.invalid("Invalid routine scope")}
                try RoutineDefinition.validateDate(start);try RoutineDefinition.validateDate(end)
            },afterBind:{row,insert in
                if try self.source.db.text(row,7)=="running" {
                    let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
                    sqlite3_bind_text(insert,8,"interrupted",-1,transient);sqlite3_bind_double(insert,6,Date().timeIntervalSince1970)
                    sqlite3_bind_text(insert,10,"Restored interrupted run; automatic execution stays off.",-1,transient)
                }
            })
            if source.schema>=29 {
                let originals=RoutineRunOriginalStore(db:RoutineDatabase(handle:source.db.handle!)),target=RoutineRunOriginalStore(db:RoutineDatabase(handle:handle))
                _=try rows("routine_run_originals",columns:"run_id") {row in
                    let id=try self.source.db.text(row,0)
                    guard let original=try originals.read(id),let frame=try target.frame(id),try originals.frame(id)==frame else {throw BackupFileError.invalid("Restored run differs from its recorded original")}
                    let payload=try original.encoded()
                    try self.destination.incomingRunProjection.withRun(frame,payload:payload) {try target.replace(id,payload:payload,frame:frame)}
                    guard let retained=try target.read(id),try retained.encoded()==original.encoded() else {throw BackupFileError.invalid("Restored run original differs")}
                }
            }
        }

    }
}

extension LibraryBackup {
    @discardableResult public static func restore(_ archive: URL, to destination: URL, expectedFingerprint: String? = nil,
                                                  progress: (LibraryBackupProgress) throws -> Void = { _ in }) throws -> LibraryBackupInfo {
        try BackupWorkspace.requireNewDestination(destination)
        _ = try BackupWorkspace.cleanupAbandoned()
        _ = try BackupWorkspace.cleanupAbandoned(in:destination.deletingLastPathComponent())
        let source = try BackupFileTree(root:archive), parent = try BackupFileTree(root:destination.deletingLastPathComponent())
        guard try !source.isAncestor(of:parent) else { throw BackupFileError.invalid("Restore outside the backup package") }
        let checked = try inspect(archive,workspaceParent:destination.deletingLastPathComponent(),allowExternalWorkspace:true,progress:progress)
        let headerData = try source.read("header.json",limit:65536), fingerprint = BackupSHA256.hex(headerData)
        guard fingerprint == (expectedFingerprint ?? checked.archiveFingerprint) else { throw BackupFileError.changed("Backup changed after inspection") }
        let header = try JSONDecoder().decode(LibraryBackupHeader.self,from:headerData); try header.validate()
        let scratch = try BackupWorkspace(in:destination.deletingLastPathComponent(),label:"oswind-restore-input"), output = try BackupWorkspace(in:destination.deletingLastPathComponent(),label:"oswind-restore-partial")
        defer { withExtendedLifetime(scratch) {} }
        let index = try BackupManifestIndex(scratch.url.appendingPathComponent("manifest-index.sqlite")), hashes = try RestoreContentIndex(scratch.url.appendingPathComponent("content-index.sqlite"))
        defer { index.close(); hashes.close(); withExtendedLifetime(scratch) {} }
        try index.load(from:source,expectedCount:header.info.mediaFiles,expectedDigest:header.manifest)
        _ = try source.pin("memory.sqlite",to:scratch.tree,as:"memory.sqlite")
        guard try scratch.tree.digest("memory.sqlite")==header.database else { throw BackupFileError.changed("Backup database changed after inspection") }
        let reader = try BackupDataReader(scratch.url.appendingPathComponent("memory.sqlite")); defer { reader.close() }
        let target = try MemoryStore(root:output.url); defer { target.discardRestoreConnection() }
        let rows = RestoreRows(source:reader,destination:target,index:index,hashes:hashes)
        var completed: Int64 = 0
        try index.forEachActive { pending in
            guard let entry = try index.entry(for:pending.sourcePath), let path = try rows.mappedPath(pending.sourcePath) else { throw BackupFileError.invalid("Missing restore media mapping") }
            _ = try source.pin(entry.member,to:output.tree,as:path) { bytes in try progress(LibraryBackupProgress(phase:"Restoring media",completedItems:completed,totalItems:header.info.mediaFiles,copiedBytes:bytes)) }
            guard try output.tree.digest(path)==BackupFileDigest(bytes:entry.bytes,sha256:entry.sha256) else { throw BackupFileError.changed("Backup media changed after inspection") }
            completed = try BackupMath.add(completed,1)
        }
        try target.withRestoreTransaction { handle in try rows.restore(into:handle,progress:progress) }
        let verify = try BackupDataReader(output.url.appendingPathComponent("memory.sqlite"))
        let counts = try verify.counts(); verify.close()
        guard counts.0==header.info.memories, counts.1==header.info.conversations, counts.2==header.info.turns else { throw BackupFileError.invalid("Restored library counts differ") }
        let settingsData = try source.read("settings.json",limit:1_048_576)
        let settingsDigest = BackupFileDigest(bytes:Int64(settingsData.count),sha256:BackupSHA256.hex(settingsData))
        guard settingsDigest==header.settings else { throw BackupFileError.changed("Backup settings changed after inspection") }
        let settings = quietSettings(try JSONDecoder().decode(AppSettings.self,from:settingsData)); try settings.save(root:output.url)
        try target.sealRestoredLibrary()
        try progress(LibraryBackupProgress(phase:"Publishing restored library",completedItems:completed,totalItems:header.info.mediaFiles))
        try output.publish(as:destination)
        var result = header.info; result.archiveFingerprint = fingerprint;result.discardedVisualIndexes=rows.discardedVisualIndexes; return result
    }
}
