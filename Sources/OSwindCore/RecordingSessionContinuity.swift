import Foundation
import CSQLite

/// Optional public transport provenance. This is neither source content nor a
/// device identity, credential, enrollment or publication grant. Losing it must
/// refuse re-export of an opaque peer session, never infer a new namespace.
/// Built-in SQL triggers invalidate it for compatible native source writers.
enum RecordingSessionContinuity {
    // Per-source public proof must accommodate a long audio history. This is
    // an accounting ceiling, not a preallocation of memory or media storage.
    static let defaultBudget=128*1024*1024,maximumBudget=512*1024*1024
    private static let legacyMaximumBudget=32*1024*1024
    private static let charge="160+length(CAST(new.memory_id AS BLOB))+length(new.native_session)+length(new.token)"
    static let schemas:[String:String]=[
        "recording_session_continuity_state":"CREATE TABLE recording_session_continuity_state(singleton INTEGER PRIMARY KEY CHECK(singleton=1),used_bytes INTEGER NOT NULL CHECK(used_bytes>=0),budget INTEGER NOT NULL CHECK(budget BETWEEN 1 AND 536870912 AND used_bytes<=budget))",
        "recording_session_continuity":"CREATE TABLE recording_session_continuity(memory_id TEXT PRIMARY KEY REFERENCES memories(id) ON DELETE CASCADE CHECK(length(CAST(memory_id AS BLOB)) BETWEEN 1 AND 65536),native_session BLOB NOT NULL CHECK(typeof(native_session)='blob' AND length(native_session) BETWEEN 1 AND 32768),token BLOB NOT NULL CHECK(typeof(token)='blob' AND length(token) BETWEEN 1 AND 4096),checksum TEXT NOT NULL CHECK(length(checksum)=64)) WITHOUT ROWID",
        "recording_session_continuity_session":"CREATE INDEX recording_session_continuity_session ON recording_session_continuity(native_session,token,memory_id)",
        "recording_session_continuity_budget":"CREATE TRIGGER recording_session_continuity_budget BEFORE INSERT ON recording_session_continuity BEGIN SELECT CASE WHEN (SELECT used_bytes+\(charge)>budget FROM recording_session_continuity_state WHERE singleton=1) THEN RAISE(ABORT,'Recording session continuity metadata is full') END; END",
        "recording_session_continuity_added":"CREATE TRIGGER recording_session_continuity_added AFTER INSERT ON recording_session_continuity BEGIN UPDATE recording_session_continuity_state SET used_bytes=used_bytes+\(charge) WHERE singleton=1; END",
        "recording_session_continuity_removed":"CREATE TRIGGER recording_session_continuity_removed AFTER DELETE ON recording_session_continuity BEGIN UPDATE recording_session_continuity_state SET used_bytes=used_bytes-(\(charge.replacingOccurrences(of:"new.",with:"old."))) WHERE singleton=1; END",
        "recording_session_continuity_immutable":"CREATE TRIGGER recording_session_continuity_immutable BEFORE UPDATE ON recording_session_continuity BEGIN SELECT RAISE(ABORT,'Replace recording session continuity atomically'); END",
        "recording_session_continuity_source_delete":"CREATE TRIGGER recording_session_continuity_source_delete AFTER DELETE ON memories BEGIN DELETE FROM recording_session_continuity WHERE memory_id=old.id; END",
        "recording_session_continuity_source_change":"CREATE TRIGGER recording_session_continuity_source_change AFTER UPDATE OF id,kind,payload ON memories WHEN old.id IS NOT new.id OR old.kind IS NOT new.kind OR json_extract(CAST(old.payload AS TEXT),'$.audioSessionID') IS NOT json_extract(CAST(new.payload AS TEXT),'$.audioSessionID') BEGIN DELETE FROM recording_session_continuity WHERE memory_id=old.id; END"
    ]
    /// Read-only and bounded by the fixed schema. Never install from a read.
    private struct ReadAdmission {let hasProofs:Bool,hasCatalog:Bool}
    struct AliasRead {
        let direct:[Data:SyncSessionToken],groups:[Data:SyncSessionToken]
        let identityCatalogMayExist:Bool
    }
    static func available(_ db:RoutineDatabase)throws->Bool {try readAdmission(db) != nil}
    private static func readAdmission(_ db:RoutineDatabase)throws->ReadAdmission? {
        // Check every reserved object in one fresh schema read. Do not cache
        // this admission: compatible writers can change the schema after open.
        let names=schemas.keys.sorted(),schema=try db.statement("SELECT name,sql FROM sqlite_master WHERE name IN ("+names.map {_ in "?"}.joined(separator:",")+")")
        defer {sqlite3_finalize(schema)}
        for (index,name) in names.enumerated() {db.bind(schema,Int32(index+1),name)}
        var seen=Set<String>(),storedMaximum=maximumBudget,code=sqlite3_step(schema)
        while code==SQLITE_ROW {
            let name=db.text(schema,0),actual=db.text(schema,1)
            guard let expected=schemas[name],seen.insert(name).inserted else {throw OSwindError.database("Recording session continuity protection differs")}
            if name=="recording_session_continuity_state",actual==expected.replacingOccurrences(of:"536870912",with:"33554432") {storedMaximum=legacyMaximumBudget}
            else {guard actual==expected else {throw OSwindError.database("Recording session continuity protection differs")}}
            code=sqlite3_step(schema)
        }
        guard code==SQLITE_DONE else {throw db.error()}
        guard seen.isEmpty || seen.count==schemas.count else {throw OSwindError.database("Recording session continuity protection is incomplete")}
        guard !seen.isEmpty else {return nil}
        let catalogNames=SyncIdentityCatalog.protectedSchemaNames
        let row=try db.statement("SELECT used_bytes,budget,EXISTS(SELECT 1 FROM recording_session_continuity LIMIT 1),(SELECT count(*) FROM sqlite_master WHERE name IN ("+catalogNames.map {_ in "?"}.joined(separator:",")+")) FROM recording_session_continuity_state WHERE singleton=1");defer {sqlite3_finalize(row)}
        for (index,name) in catalogNames.enumerated() {db.bind(row,Int32(index+1),name)}
        guard sqlite3_step(row)==SQLITE_ROW,sqlite3_column_type(row,0)==SQLITE_INTEGER,sqlite3_column_type(row,1)==SQLITE_INTEGER,
              sqlite3_column_int64(row,0)>=0,sqlite3_column_int64(row,0)<=sqlite3_column_int64(row,1),(1...Int64(storedMaximum)).contains(sqlite3_column_int64(row,1)) else {throw OSwindError.database("Recording session continuity budget differs")}
        return .init(hasProofs:sqlite3_column_int(row,2) != 0,hasCatalog:sqlite3_column_int64(row,3)>0)
    }
    static func install(_ db:RoutineDatabase)throws {
        guard sqlite3_get_autocommit(db.handle)==0 else {throw OSwindError.invalid("Install recording session continuity in its owning transaction")}
        if try available(db) {return}
        for name in ["recording_session_continuity_state","recording_session_continuity"] {try db.execute(schemas[name]!)}
        try db.execute("INSERT INTO recording_session_continuity_state VALUES(1,0,\(defaultBudget))")
        for (name,sql) in schemas.sorted(by:{$0.key<$1.key}) where name != "recording_session_continuity_state" && name != "recording_session_continuity" {try db.execute(sql)}
    }
    static func checkAccounting(_ db:RoutineDatabase)throws {
        guard try available(db) else {return}
        let sum=charge.replacingOccurrences(of:"new.",with:"")
        guard try db.eraseCount("SELECT used_bytes=(SELECT COALESCE(SUM(\(sum)),0) FROM recording_session_continuity) FROM recording_session_continuity_state WHERE singleton=1")==1 else {throw OSwindError.database("Recording session continuity accounting differs")}
    }
    private static func blob(_ row:OpaquePointer,_ column:Int32,maximum:Int)throws->Data {
        let size=Int(sqlite3_column_bytes(row,column))
        guard sqlite3_column_type(row,column)==SQLITE_BLOB,size>0,size<=maximum,let pointer=sqlite3_column_blob(row,column) else {throw OSwindError.database("Recording session continuity bytes differ")}
        return Data(bytes:pointer,count:size)
    }
    private static func checksum(_ id:String,_ native:Data,_ token:Data)throws->String {
        SyncProtocolLimits.hex(Data("OSwind.recording.session-continuity.v1\0".utf8)+(try SyncRowSnapshot([.text(Data(id.utf8)),.blob(native),.blob(token)]).encoded()))
    }
    static func validate(native:String,token:SyncSessionToken)throws {
        try token.validate()
        guard !native.isEmpty,native.utf8.count<=32768 else {throw OSwindError.invalid("Recording session continuity native ID differs")}
        if Data(native.utf8) != Data(token.localProjection.utf8) {
            guard !(native.hasPrefix("sync-") && native.utf8.count==106),
                  try SyncSessionToken(origin:token.origin,localID:native)==token else {throw OSwindError.invalid("Recording session continuity token differs")}
        }
    }
    private static func requestedSources(_ sources:[(id:String,session:String)])throws->[Data:Data] {
        guard sources.count<=512 else {throw OSwindError.invalid("Read at most 512 recording session continuities")}
        var wanted=[Data:Data]()
        for source in sources {
            let id=Data(source.id.utf8),native=Data(source.session.utf8)
            guard !id.isEmpty,id.count<=SyncProtocolLimits.operationBytes,!native.isEmpty,native.count<=32768,
                  wanted[id]==nil || wanted[id]==native else {throw OSwindError.invalid("Recording session continuity lookup differs")}
            wanted[id]=native
        }
        return wanted
    }
    static func tokens(_ sources:[(id:String,session:String)],db:RoutineDatabase)throws->[Data:SyncSessionToken] {
        guard sources.count<=512 else {throw OSwindError.invalid("Read at most 512 recording session continuities")}
        guard !sources.isEmpty,try available(db) else {return [:]}
        return try checkedTokens(sources,db:db)
    }
    private static func checkedTokens(_ sources:[(id:String,session:String)],db:RoutineDatabase)throws->[Data:SyncSessionToken] {
        let wanted=try requestedSources(sources)
        let row=try db.statement("SELECT memory_id,native_session,token,checksum FROM recording_session_continuity WHERE memory_id IN ("+Array(repeating:"?",count:sources.count).joined(separator:",")+")");defer {sqlite3_finalize(row)}
        for (index,source) in sources.enumerated() {db.bind(row,Int32(index+1),source.id)}
        var result=[Data:SyncSessionToken](),code=sqlite3_step(row)
        while code==SQLITE_ROW {
            try Task.checkCancellation()
            guard sqlite3_column_type(row,0)==SQLITE_TEXT else {throw OSwindError.database("Recording session continuity source differs")}
            let id=db.text(row,0),native=try blob(row,1,maximum:32768),encoded=try blob(row,2,maximum:4096)
            guard wanted[Data(id.utf8)]==native,let session=String(data:native,encoding:.utf8),db.text(row,3)==(try checksum(id,native,encoded)) else {throw OSwindError.database("Recording session continuity relationship differs")}
            let token=try JSONDecoder().decode(SyncSessionToken.self,from:encoded);try validate(native:session,token:token)
            guard try SyncProtocolLimits.encode(token)==encoded else {throw OSwindError.database("Recording session continuity token is not canonical")}
            result[Data(id.utf8)]=token;code=sqlite3_step(row)
        }
        guard code==SQLITE_DONE else {throw db.error()};return result
    }
    /// One indexed first-token seek and one different-token seek per request.
    /// A late member of an existing exact native session keeps its public
    /// namespace after enrollment changes. Multiple tokens refuse; no title,
    /// chronology or arbitrary representative decides a logical recording.
    static func rawSessionTokens(_ sources:[(id:String,session:String)],db:RoutineDatabase)throws->[Data:SyncSessionToken] {
        guard sources.count<=512 else {throw OSwindError.invalid("Read at most 512 recording session continuities")}
        let candidates=sources.filter {!$0.session.isEmpty && $0.session.utf8.count<=4096 && !($0.session.hasPrefix("sync-") && $0.session.utf8.count==106)}
        guard !candidates.isEmpty,try available(db) else {return [:]}
        return try checkedRawSessionTokens(candidates,db:db)
    }
    private static func checkedRawSessionTokens(_ candidates:[(id:String,session:String)],db:RoutineDatabase)throws->[Data:SyncSessionToken] {
        let wanted=try requestedSources(candidates)
        let query="""
        WITH requested AS (
            SELECT json_extract(value,'$[0]') AS requested_id,CAST(json_extract(value,'$[1]') AS BLOB) AS requested_session FROM json_each(?)
        )
        SELECT r.requested_id,p.memory_id,p.native_session,p.token,p.checksum,
            (SELECT q.memory_id FROM recording_session_continuity q INDEXED BY recording_session_continuity_session
                WHERE q.native_session=p.native_session AND q.token>p.token ORDER BY q.token,q.memory_id LIMIT 1)
        FROM requested r JOIN recording_session_continuity p ON p.memory_id=(
            SELECT f.memory_id FROM recording_session_continuity f INDEXED BY recording_session_continuity_session
                WHERE f.native_session=r.requested_session ORDER BY f.token,f.memory_id LIMIT 1)
        """
        let row=try db.statement(query);defer {sqlite3_finalize(row)}
        db.bind(row,1,String(decoding:try SyncProtocolLimits.encode(candidates.map {[$0.id,$0.session]}),as:UTF8.self))
        var result=[Data:SyncSessionToken](),code=sqlite3_step(row)
        while code==SQLITE_ROW {
            try Task.checkCancellation()
            guard sqlite3_column_type(row,0)==SQLITE_TEXT,sqlite3_column_type(row,1)==SQLITE_TEXT else {throw OSwindError.database("Recording session continuity source differs")}
            let request=Data(db.text(row,0).utf8),id=db.text(row,1),native=try blob(row,2,maximum:32768),encoded=try blob(row,3,maximum:4096)
            guard wanted[request]==native,let session=String(data:native,encoding:.utf8),db.text(row,4)==(try checksum(id,native,encoded)) else {throw OSwindError.database("Recording session continuity relationship differs")}
            let token=try JSONDecoder().decode(SyncSessionToken.self,from:encoded);try validate(native:session,token:token)
            guard try SyncProtocolLimits.encode(token)==encoded else {throw OSwindError.database("Recording session continuity token is not canonical")}
            guard sqlite3_column_type(row,5)==SQLITE_NULL else {throw OSwindError.unavailable("Native recording session has conflicting public continuity")}
            result[request]=token;code=sqlite3_step(row)
        }
        guard code==SQLITE_DONE else {throw db.error()};return result
    }
    /// One fresh read admission for both alias kinds. Empty proof/catalog
    /// namespaces avoid empty source probes, never schema or budget checks.
    /// The admission is local to this synchronous call, with no persistent cache.
    static func aliasTokens(_ sources:[(id:String,session:String)],db:RoutineDatabase)throws->AliasRead {
        guard sources.count<=512 else {throw OSwindError.invalid("Read at most 512 recording session continuities")}
        guard !sources.isEmpty else {return .init(direct:[:],groups:[:],identityCatalogMayExist:false)}
        guard let admission=try readAdmission(db) else {return .init(direct:[:],groups:[:],identityCatalogMayExist:true)}
        if !admission.hasProofs {
            _=try requestedSources(sources)
            return .init(direct:[:],groups:[:],identityCatalogMayExist:admission.hasCatalog)
        }
        let direct=try checkedTokens(sources,db:db)
        let candidates=sources.filter {!$0.session.isEmpty && $0.session.utf8.count<=4096 && !($0.session.hasPrefix("sync-") && $0.session.utf8.count==106)}
        let groups:[Data:SyncSessionToken]
        if candidates.isEmpty {groups=[:]}else {groups=try checkedRawSessionTokens(candidates,db:db)}
        return .init(direct:direct,groups:groups,identityCatalogMayExist:admission.hasCatalog)
    }
    /// Caller supplies a checked current native source and admitted wire token.
    static func retain(_ db:RoutineDatabase,memory:Memory,token:SyncSessionToken)throws {
        guard memory.kind == .audio,let native=memory.audioSessionID else {throw OSwindError.invalid("Retain recording session continuity only for grouped audio")}
        try validate(native:native,token:token);try install(db)
        if let group=try rawSessionTokens([(memory.id,native)],db:db)[Data(memory.id.utf8)] {
            guard group==token else {throw OSwindError.invalid("An unchanged native recording session cannot acquire a different public token")}
        }
        if let old=try tokens([(memory.id,native)],db:db)[Data(memory.id.utf8)] {
            guard old==token else {throw OSwindError.invalid("Recording session continuity cannot change an unchanged native session")};return
        }
        let encoded=try SyncProtocolLimits.encode(token),bytes=Data(native.utf8),put=try db.statement("INSERT INTO recording_session_continuity VALUES(?,?,?,?)");defer {sqlite3_finalize(put)}
        db.bind(put,1,memory.id);for (column,value) in [(Int32(2),bytes),(Int32(3),encoded)] {_ = value.withUnsafeBytes {sqlite3_bind_blob(put,column,$0.baseAddress,Int32(value.count),db.transient)}}
        db.bind(put,4,try checksum(memory.id,bytes,encoded));try db.done(put)
    }
}
