#if DEBUG && targetEnvironment(simulator)
import Foundation
import EntrixyCore

@MainActor private final class StageErasureStorage:AccessErasureReceiptStorage {
    var receipts:[AccessErasureReceipt]=[]
    func load() throws -> [AccessErasureReceipt]{receipts}
    func save(_ values:[AccessErasureReceipt]) throws{receipts=values}
}
@MainActor private final class StageErasureTransport:AccessErasureTransport {
    func preview(_ authorization:AccessErasureAuthorization) async throws -> AccessErasurePreview {
        let scope=try authorization.target.scope
        return .init(scope:scope,subjectID:1,expectedPlan:String(repeating:"a",count:64),
            counts:scope == .guest ? ["user_keys":2] : ["hosts":1,"numbers":1,"devices":1,"user_keys":2],descendants:scope == .guest ? 1 : nil)
    }
    func execute(_ authorization:AccessErasureAuthorization,receipt:AccessErasureReceipt,cascadeConfirmed:Bool) async throws -> AccessErasureResult {
        let json:[String:Any]=["request_id":receipt.id,"scope":receipt.target.scope.rawValue,"status":"completed",
            "completed_at":Int(Date().timeIntervalSince1970),"counts":receipt.preview.counts,
            "website_account_deleted":false,"external_copies_unchanged":true,"offline_controller_access_revoked":false]
        return try JSONDecoder().decode(AccessErasureResult.self,from:JSONSerialization.data(withJSONObject:json))
    }
    func status(_ receipt:AccessErasureReceipt) async throws -> AccessErasureResult {throw AccessErasureFailure.server(404,"access-erasure-fixture")}
}
@MainActor enum StageErasureCapture {
    static func operations() throws -> AccessErasureOperations? {
        guard StageTwoCapture.current == .dataDeletion || StageTwoCapture.current == .guestErasure else{return nil}
        return try AccessErasureOperations(storage:StageErasureStorage(),transport:StageErasureTransport())
    }
}
#endif
