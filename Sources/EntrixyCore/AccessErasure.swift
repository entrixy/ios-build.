import Foundation

public enum AccessErasureScope: String, Codable { case device, guest }
public struct AccessErasureTarget: Codable, Equatable, Identifiable {
    public let scope: AccessErasureScope
    public let server: String
    public let localID: String
    public var id: String { scope.rawValue + ":" + server + ":" + localID }
    public init(scope:AccessErasureScope,server:String,localID:String) throws {
        self.scope=scope;self.server=try GuestInvite.normalizeServer(server);self.localID=localID;try validate()
    }
    public func validate() throws {
        guard try GuestInvite.normalizeServer(server)==server,!localID.isEmpty,localID.utf8.count<=2048,
              !localID.contains("\n"),!localID.contains("\r") else {throw GuestCrypto.Failure.invalidEnvelope}
    }
}
public struct AccessErasurePreview: Codable, Equatable {
    public let scope: AccessErasureScope
    public let subjectID: Int
    public let expectedPlan: String
    public let counts: [String:Int]
    public let descendants: Int?
    enum CodingKeys:String,CodingKey {case scope,subjectID="subject_id",expectedPlan="expected_plan",counts,descendants}
    public init(scope:AccessErasureScope,subjectID:Int,expectedPlan:String,counts:[String:Int],descendants:Int?=nil) {
        self.scope=scope;self.subjectID=subjectID;self.expectedPlan=expectedPlan;self.counts=counts;self.descendants=descendants
    }
    public func validate() throws {
        guard subjectID>0,Self.hex(expectedPlan,64),counts.count<=128,
              counts.allSatisfy({$0.key.range(of:"^[a-z_]{1,64}$",options:.regularExpression) != nil && (0...Int(Int32.max)).contains($0.value)}),
              descendants.map({(0...5000).contains($0)}) ?? true,
              scope != .guest || (counts["hosts",default:0]==0 && counts["numbers",default:0]==0 && counts["devices",default:0]==0) else {throw GuestCrypto.Failure.invalidEnvelope}
    }
    static func hex(_ s:String,_ n:Int)->Bool {s.count==n && s.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)})}
}
public struct AccessErasureResult: Codable, Equatable {
    public let requestID: String
    public let scope: AccessErasureScope
    public let status: String
    public let completedAt: Int64
    public let counts: [String:Int]
    public let websiteAccountDeleted: Bool
    public let externalCopiesUnchanged: Bool
    public let offlineControllerAccessRevoked: Bool
    enum CodingKeys:String,CodingKey {
        case requestID="request_id",scope,status,completedAt="completed_at",counts,websiteAccountDeleted="website_account_deleted"
        case externalCopiesUnchanged="external_copies_unchanged",offlineControllerAccessRevoked="offline_controller_access_revoked"
    }
    public func validate() throws {
        guard AccessErasurePreview.hex(requestID,32),status=="completed",completedAt>0,completedAt<=4_102_444_800,!websiteAccountDeleted,
              externalCopiesUnchanged,!offlineControllerAccessRevoked,counts.count<=128,
              counts.values.allSatisfy({(0...Int(Int32.max)).contains($0)}) else {throw GuestCrypto.Failure.invalidEnvelope}
    }
}
public struct AccessErasureReceipt: Codable, Equatable, Identifiable {
    public let id: String
    public let token: String
    public let target: AccessErasureTarget
    public let createdAt: Int64
    public let preview: AccessErasurePreview
    public var sent: Bool
    public var result: AccessErasureResult?
    public init(target:AccessErasureTarget,preview:AccessErasurePreview) throws {
        id=UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
        token=GuestCrypto.randomBytes(count:32).map{String(format:"%02x",$0)}.joined()
        self.target=target;createdAt=Int64(Date().timeIntervalSince1970);self.preview=preview;sent=false;result=nil;try validate()
    }
    public func validate() throws {
        try target.validate();try preview.validate()
        guard AccessErasurePreview.hex(id,32),AccessErasurePreview.hex(token,64),target.scope==preview.scope,createdAt>0,createdAt<=4_102_444_800 else {throw GuestCrypto.Failure.invalidEnvelope}
        if let result {try result.validate();guard sent,result.scope==target.scope,result.requestID==id else {throw GuestCrypto.Failure.invalidEnvelope}}
    }
    public func request(cascadeConfirmed:Bool)->[String:Any] {
        ["operation":"execute","scope":target.scope.rawValue,"subject_id":preview.subjectID,"request_id":id,"receipt":token,
         "confirmation":"DELETE","cascade_confirmed":cascadeConfirmed,"expected_plan":preview.expectedPlan]
    }
}
public enum AccessErasureAuthorization {
    case device(server:String,credentials:OwnerCredentials,fingerprint:String)
    case guest(invite:GuestInvite,fingerprint:String)
    public var target:AccessErasureTarget {
        get throws {
            switch self {
            case let .device(server,credentials,_):return try .init(scope:.device,server:server,localID:credentials.deviceID)
            case let .guest(invite,_):return try .init(scope:.guest,server:invite.server,localID:invite.id)
            }
        }
    }
}
public enum AccessErasureFailure:Error,Equatable {case busy,confirmation,missingAuthorization,server(Int,String)}
@MainActor public protocol AccessErasureReceiptStorage {
    func load() throws -> [AccessErasureReceipt]
    func save(_ receipts:[AccessErasureReceipt]) throws
}
public protocol AccessErasureTransport {
    func preview(_ authorization:AccessErasureAuthorization) async throws -> AccessErasurePreview
    func execute(_ authorization:AccessErasureAuthorization,receipt:AccessErasureReceipt,cascadeConfirmed:Bool) async throws -> AccessErasureResult
    func status(_ receipt:AccessErasureReceipt) async throws -> AccessErasureResult
}
/// A receipt and SENT must reach protected storage before the destructive HTTP
/// request. An uncertain response never means "completed" or a fresh request ID.
@MainActor public final class AccessErasureOperations {
    public private(set) var receipts:[AccessErasureReceipt]
    public private(set) var busy=false
    private let storage:AccessErasureReceiptStorage
    private let transport:AccessErasureTransport
    public init(storage:AccessErasureReceiptStorage,transport:AccessErasureTransport) throws {
        self.storage=storage;self.transport=transport;receipts=try storage.load()
        guard receipts.count<=1000,Set(receipts.map(\.id)).count==receipts.count else {throw GuestCrypto.Failure.invalidEnvelope}
        for receipt in receipts {try receipt.validate()}
    }
    private func persist(_ values:[AccessErasureReceipt]) throws {
        guard values.count<=1000 else {throw GuestCrypto.Failure.invalidEnvelope}
        for value in values {try value.validate()}
        try storage.save(values);receipts=values
    }
    public func prepare(_ authorization:AccessErasureAuthorization) async throws -> AccessErasureReceipt {
        guard !busy else {throw AccessErasureFailure.busy};busy=true;defer{busy=false}
        let target=try authorization.target
        if let existing=receipts.last(where:{$0.target==target && $0.result==nil && $0.sent}) {return existing}
        let preview=try await transport.preview(authorization);try preview.validate()
        guard preview.scope==target.scope else {throw GuestCrypto.Failure.invalidEnvelope}
        let receipt=try AccessErasureReceipt(target:target,preview:preview)
        try persist(receipts.filter{!($0.target==target && !$0.sent)}+[receipt]);return receipt
    }
    public func execute(_ id:String,authorization:AccessErasureAuthorization,confirmation:String,cascadeConfirmed:Bool) async throws -> AccessErasureResult {
        guard !busy else {throw AccessErasureFailure.busy}
        guard confirmation=="DELETE",let index=receipts.firstIndex(where:{$0.id==id}) else {throw AccessErasureFailure.confirmation}
        let receipt=receipts[index]
        guard try authorization.target==receipt.target else {throw AccessErasureFailure.missingAuthorization}
        if let result=receipt.result {return result}
        if (receipt.target.scope == .device || (receipt.preview.descendants ?? 0)>0) && !cascadeConfirmed {throw AccessErasureFailure.confirmation}
        busy=true;defer{busy=false}
        var values=receipts;values[index].sent=true
        try persist(values) // failure here sends nothing and never creates identity
        do {
            let result=try await transport.execute(authorization,receipt:receipts[index],cascadeConfirmed:cascadeConfirmed)
            try result.validate();guard result.scope==receipt.target.scope,result.requestID==receipt.id else {throw GuestCrypto.Failure.invalidEnvelope}
            values=receipts;values[index].result=result;try persist(values);return result
        } catch {
            if case AccessErasureFailure.server(_,"erasure_plan_changed")=error {
                values=receipts;values[index].sent=false;try persist(values)
            }
            throw error
        }
    }
    public func check(_ id:String) async throws -> AccessErasureResult {
        guard !busy else {throw AccessErasureFailure.busy}
        guard let index=receipts.firstIndex(where:{$0.id==id}) else {throw GuestCrypto.Failure.invalidEnvelope}
        if let result=receipts[index].result {return result}
        guard receipts[index].sent else {throw AccessErasureFailure.confirmation}
        busy=true;defer{busy=false}
        let result=try await transport.status(receipts[index]);try result.validate()
        guard result.scope==receipts[index].target.scope,result.requestID==receipts[index].id else {throw GuestCrypto.Failure.invalidEnvelope}
        var values=receipts;values[index].result=result;try persist(values);return result
    }
    public func discardUnsent(_ id:String) throws {
        guard !busy,let receipt=receipts.first(where:{$0.id==id}),!receipt.sent else {throw AccessErasureFailure.busy}
        try persist(receipts.filter{$0.id != id})
    }
}
