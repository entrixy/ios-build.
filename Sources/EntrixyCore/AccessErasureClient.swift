import Foundation

public final class AccessErasureClient:AccessErasureTransport {
    private let owner:OwnerAPI
    private let guest:GuestAPI
    public init(owner:OwnerAPI=OwnerAPI(),guest:GuestAPI=GuestAPI()) {self.owner=owner;self.guest=guest}
    private func request(_ authorization:AccessErasureAuthorization,body:[String:Any]) async throws -> Data {
        do {
            switch authorization {
            case let .device(server,credentials,fingerprint):return try await owner.accessErasure(server:server,credentials:credentials,fingerprint:fingerprint,body:body)
            case let .guest(invite,fingerprint):return try await guest.post(invite:invite,fingerprint:fingerprint,endpoint:"access_erasure",body:JSONSerialization.data(withJSONObject:body,options:.sortedKeys))
            }
        } catch let error as OwnerAPI.Failure {throw AccessErasureFailure.server(error.status,error.code)}
        catch let error as GuestAPI.Failure {throw AccessErasureFailure.server(error.status,error.code)}
    }
    public func preview(_ authorization:AccessErasureAuthorization) async throws -> AccessErasurePreview {
        let target=try authorization.target
        let data=try await request(authorization,body:["operation":"preview","scope":target.scope.rawValue])
        let preview=try JSONDecoder().decode(AccessErasurePreview.self,from:data);try preview.validate();guard preview.scope==target.scope else{throw GuestCrypto.Failure.invalidEnvelope};return preview
    }
    public func execute(_ authorization:AccessErasureAuthorization,receipt:AccessErasureReceipt,cascadeConfirmed:Bool) async throws -> AccessErasureResult {
        try receipt.validate()
        guard receipt.sent,try authorization.target==receipt.target else{throw GuestCrypto.Failure.invalidEnvelope}
        let data=try await request(authorization,body:receipt.request(cascadeConfirmed:cascadeConfirmed))
        let result=try JSONDecoder().decode(AccessErasureResult.self,from:data);try result.validate();guard result.scope==receipt.target.scope,result.requestID==receipt.id else{throw GuestCrypto.Failure.invalidEnvelope};return result
    }
    public func status(_ receipt:AccessErasureReceipt) async throws -> AccessErasureResult {
        try receipt.validate()
        do {
            let data=try await owner.accessErasure(server:receipt.target.server,credentials:nil,fingerprint:nil,
                body:["operation":"status","request_id":receipt.id,"receipt":receipt.token])
            let result=try JSONDecoder().decode(AccessErasureResult.self,from:data);try result.validate();guard result.scope==receipt.target.scope,result.requestID==receipt.id else{throw GuestCrypto.Failure.invalidEnvelope};return result
        } catch let error as OwnerAPI.Failure {throw AccessErasureFailure.server(error.status,error.code)}
    }
}
