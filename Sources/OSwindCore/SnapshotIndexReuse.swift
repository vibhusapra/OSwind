import Foundation
import CSQLite

/// Reuse only indexes for identical newly observed content. This does not copy
/// evidence/curation links or load a model. Every write uses the normal vector
/// and passage admission APIs, including current target-revision checks.
extension MemoryStore {
    func reuseSnapshotIndexes(from sourceID:String,to memory:Memory)throws {
        struct Model {var id:String;var parent:[Float];var passages:[PassageVector]?}
        let models:[Model]=try withRoutineDatabase {db in
            guard let source=try get(sourceID),source.contentHash==memory.contentHash,
                  let sourceDigest=SnapshotRecordIdentity.digest(source),let targetDigest=SnapshotRecordIdentity.digest(memory),sourceDigest==targetDigest else {return []}
            var budget=8*1024*1024,parents=[String:[Float]]()
            func valid(_ vector:[Float])->Bool {vector.count<=8192 && CosineScorer(vector) != nil}
            if let id=source.embeddingModel,id.utf8.count<=1024,let vector=source.embedding,valid(vector) {parents[id]=vector;budget-=vector.count*4}
            func vector(_ statement:OpaquePointer,_ column:Int32,_ dimension:Int)->[Float]? {
                let bytes=Int(sqlite3_column_bytes(statement,column))
                guard (1...8192).contains(dimension),bytes==dimension*4,bytes<=budget,let data=sqlite3_column_blob(statement,column) else {return nil}
                let values=[Float](unsafeUninitializedCapacity:dimension) {buffer,count in memcpy(buffer.baseAddress!,data,bytes);count=dimension}
                guard valid(values) else {return nil};budget-=bytes;return values
            }
            let base=try db.statement("SELECT model,dimension,vector FROM semantic_vectors WHERE memory_id=? AND content_hash=? ORDER BY model LIMIT 32")
            defer {sqlite3_finalize(base)};db.bind(base,1,sourceID);db.bind(base,2,memory.contentHash)
            var step=sqlite3_step(base)
            while step==SQLITE_ROW {
                try Task.checkCancellation()
                if sqlite3_column_bytes(base,0)<=1024,let name=sqlite3_column_text(base,0),let value=vector(base,2,Int(sqlite3_column_int(base,1))) {parents[String(cString:name)]=value}
                step=sqlite3_step(base)
            }
            guard step==SQLITE_DONE else {throw db.error()}
            let plan=SemanticPassagePlan.make(memory);var result=[Model]()
            for (id,parent) in parents.sorted(by:{$0.key<$1.key}).prefix(32) {
                try Task.checkCancellation();var records:[PassageVector]?
                let manifest=try db.statement("SELECT count FROM passage_manifests WHERE memory_id=? AND model=? AND content_hash=? AND version=?")
                defer {sqlite3_finalize(manifest)};db.bind(manifest,1,sourceID);db.bind(manifest,2,id);db.bind(manifest,3,memory.contentHash);sqlite3_bind_int(manifest,4,Int32(SemanticPassagePlan.version))
                let manifestStep=sqlite3_step(manifest)
                guard manifestStep==SQLITE_ROW || manifestStep==SQLITE_DONE else {throw db.error()}
                if manifestStep==SQLITE_ROW,sqlite3_column_int(manifest,0)==plan.count,plan.count<=256 {
                    let rows=try db.statement("SELECT start,length,dimension,vector FROM semantic_passages WHERE memory_id=? AND model=? ORDER BY ordinal LIMIT 257")
                    defer {sqlite3_finalize(rows)};db.bind(rows,1,sourceID);db.bind(rows,2,id)
                    var read=[PassageVector](),validRows=true;var step=sqlite3_step(rows)
                    while step==SQLITE_ROW {
                        try Task.checkCancellation()
                        let range=PassageRange(start:Int(sqlite3_column_int64(rows,0)),length:Int(sqlite3_column_int64(rows,1)))
                        if read.count<plan.count,range==plan[read.count].range,Int(sqlite3_column_int(rows,2))==parent.count,let value=vector(rows,3,parent.count) {read.append(.init(range:range,vector:value))}
                        else {validRows=false;break}
                        step=sqlite3_step(rows)
                    }
                    if validRows,step==SQLITE_DONE,read.count==plan.count {records=read}
                }
                result.append(Model(id:id,parent:parent,passages:records))
            }
            return result
        }
        for model in models {
            try Task.checkCancellation()
            if memory.embeddingModel != model.id || memory.embedding != model.parent {
                guard try saveVectors([VectorRecord(memory:memory,vector:model.parent)],modelID:model.id)==1 else {continue}
            }
            if let records=model.passages {_ = try savePassages(memory:memory,modelID:model.id,records:records)}
        }
    }
}
