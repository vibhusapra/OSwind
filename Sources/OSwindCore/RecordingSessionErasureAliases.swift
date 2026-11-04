import Foundation
import CSQLite

/// Transaction-local relationships from selected canonical audio and checked
/// native source identities. Display caches, media and transcript searches are
/// not authorities for erasure; a peer need not be online to retire its name.
enum RecordingSessionErasureAliases {
    static func prepare(_ db:RoutineDatabase)throws {
        guard sqlite3_get_autocommit(db.handle)==0 else {throw OSwindError.invalid("Prepare recording erasure aliases in its owning transaction")}
        try db.execute("CREATE TEMP TABLE IF NOT EXISTS erasure_recording_session_aliases_v1(native_id TEXT NOT NULL,wire_id TEXT NOT NULL,PRIMARY KEY(native_id,wire_id)) WITHOUT ROWID; DELETE FROM temp.erasure_recording_session_aliases_v1")
        let session=RecordingRelationshipIndexes.sessionID("m")
        var cursor:String?
        while true {
            try Task.checkCancellation()
            let row=try db.statement("SELECT e.id,\(session) FROM temp.erasure_ids e JOIN memories m ON m.id=e.id WHERE m.kind='audio' AND length(CAST(\(session) AS BLOB)) BETWEEN 1 AND 32768"+(cursor == nil ? "":" AND e.id>? COLLATE BINARY")+" ORDER BY e.id COLLATE BINARY LIMIT 256")
            var entries=[(id:String,session:String)]()
            do {
                defer {sqlite3_finalize(row)};if let cursor {db.bind(row,1,cursor)}
                var code=sqlite3_step(row)
                while code==SQLITE_ROW {
                    try Task.checkCancellation()
                    guard sqlite3_column_type(row,0)==SQLITE_TEXT,sqlite3_column_type(row,1)==SQLITE_TEXT else {throw OSwindError.database("Canonical recording erasure relationship differs")}
                    entries.append((db.text(row,0),db.text(row,1)));code=sqlite3_step(row)
                }
                guard code==SQLITE_DONE else {throw db.error()}
            }
            if entries.isEmpty {break}
            let aliases=try RecordingSessionAliases.wireIDs(entries,db:db),put=try db.statement("INSERT OR IGNORE INTO temp.erasure_recording_session_aliases_v1 VALUES(?,?)")
            do {
                defer {sqlite3_finalize(put)}
                for entry in entries {
                    try Task.checkCancellation();sqlite3_reset(put);sqlite3_clear_bindings(put);db.bind(put,1,entry.session);db.bind(put,2,aliases[Data(entry.id.utf8)] ?? entry.session);try db.done(put)
                }
            }
            cursor=entries.last!.id;if entries.count<256 {break}
        }
    }
}
