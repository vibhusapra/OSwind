import Foundation

/// Additional checked grouping keys; native admission remains mandatory for
/// publication, Calendar and erasure. Display caches never grant authority.
/// A raw session and its wire projection match only through the exact existing
/// native source identity and origin. Equal raw IDs on another origin differ.
enum RecordingSessionAliases {
    static func wireIDs(_ sources:[(id:String,session:String)],db:RoutineDatabase)throws->[Data:String] {
        guard sources.count<=512 else {throw OSwindError.invalid("Read at most 512 recording aliases")}
        let candidates=sources.filter {!$0.session.isEmpty && $0.session.utf8.count<=4096 && $0.id.utf8.count<=SyncProtocolLimits.operationBytes && !($0.session.hasPrefix("sync-") && $0.session.utf8.count==106)}
        if candidates.isEmpty {return [:]}
        let continuity=try RecordingSessionContinuity.aliasTokens(candidates,db:db)
        let saved=continuity.direct,groups=continuity.groups
        let identities:[Data:SyncObjectIdentity]
        if continuity.identityCatalogMayExist {identities=try SyncIdentityCatalog.existingSourceIdentities(db,ids:candidates.map(\.id))}else {identities=[:]}
        var aliases=[Data:String]()
        for source in candidates {
            try Task.checkCancellation();let id=Data(source.id.utf8)
            if let token=groups[id] ?? saved[id] {aliases[id]=token.localProjection}
            else if let identity=identities[id] {aliases[id]=try SyncSessionToken(origin:identity.origin,localID:source.session).localProjection}
        }
        return aliases
    }
}
