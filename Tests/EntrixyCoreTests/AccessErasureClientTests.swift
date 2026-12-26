import XCTest
@testable import EntrixyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
private final class ErasureURLProtocol:URLProtocol {
    static var handler:((URLRequest)throws->Data)?
    override class func canInit(with request:URLRequest)->Bool{true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest{request}
    override func startLoading(){do{
        let data=try Self.handler!(request)
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:data);client?.urlProtocolDidFinishLoading(self)
    }catch{client?.urlProtocol(self,didFailWithError:error)}}
    override func stopLoading(){}
}
final class AccessErasureClientTests:XCTestCase {
    override func tearDown(){ErasureURLProtocol.handler=nil;super.tearDown()}
    private func client()->AccessErasureClient {
        let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[ErasureURLProtocol.self]
        return AccessErasureClient(owner:OwnerAPI(configuration:config),guest:GuestAPI(configuration:config))
    }
    private func body(_ request:URLRequest)throws->[String:Any]{
        var data=request.httpBody ?? Data()
        if let stream=request.httpBodyStream{stream.open();defer{stream.close()};var bytes=[UInt8](repeating:0,count:1024)
            while true{let n=stream.read(&bytes,maxLength:bytes.count);if n<=0{break};data.append(contentsOf:bytes.prefix(n))}}
        return try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
    }
    private func result(_ scope:String,id:String)throws->Data {try JSONSerialization.data(withJSONObject:["request_id":id,"scope":scope,"status":"completed","completed_at":1_798_000_000,"counts":["user_keys":1],"website_account_deleted":false,"external_copies_unchanged":true,"offline_controller_access_revoked":false])}
    func testOwnerPreviewUsesOnlySelectedServerDeviceProofAndNoWebsiteLogin() async throws {
        let credentials=try OwnerCredentials(deviceID:String(repeating:"a",count:32),deviceSecret:String(repeating:"b",count:64))
        ErasureURLProtocol.handler={request in
            XCTAssertEqual(request.url?.host,"erasure.invalid");XCTAssertEqual(request.url?.path,"/api/access_erasure.php")
            let json=try self.body(request);XCTAssertEqual(json["operation"] as? String,"preview");XCTAssertEqual(json["device_id"] as? String,credentials.deviceID)
            XCTAssertEqual(json["device_secret"] as? String,credentials.deviceSecret);XCTAssertNil(json["email"]);XCTAssertNil(json["account_token"])
            return try JSONSerialization.data(withJSONObject:["scope":"device","subject_id":1,"expected_plan":String(repeating:"a",count:64),"counts":["hosts":1]])
        }
        _ = try await client().preview(.device(server:"erasure.invalid",credentials:credentials,fingerprint:String(repeating:"c",count:64)))
    }
    func testGuestSignedExecuteAndReceiptOnlyStatusDoNotSendKeyOrOwnerPassword() async throws {
        let invite=GuestInvite(server:"erasure.invalid",userKey:String(repeating:"a",count:32),bundleKey:Data(repeating:1,count:32))
        let authorization=AccessErasureAuthorization.guest(invite:invite,fingerprint:String(repeating:"c",count:64))
        var receipt=try AccessErasureReceipt(target:authorization.target,preview:.init(scope:.guest,subjectID:10,expectedPlan:String(repeating:"a",count:64),counts:["user_keys":1],descendants:0));receipt.sent=true
        var calls=0
        ErasureURLProtocol.handler={request in
            calls+=1;XCTAssertEqual(request.url?.path,"/api/access_erasure.php");XCTAssertNil(request.url?.query)
            let json=try self.body(request);XCTAssertEqual(json["receipt"] as? String,receipt.token);XCTAssertNil(json["user_key"]);XCTAssertNil(json["device_secret"]);XCTAssertNil(json["email"])
            if calls==1{XCTAssertEqual(json["operation"] as? String,"execute");XCTAssertNotNil(request.value(forHTTPHeaderField:"X-Entrixy-Sig"));XCTAssertEqual(json["subject_id"] as? Int,10)}
            else{XCTAssertEqual(json["operation"] as? String,"status");XCTAssertNil(request.value(forHTTPHeaderField:"X-Entrixy-Sig"));XCTAssertNil(json["device_id"])}
            return try self.result("guest",id:receipt.id)
        }
        let api=client();_ = try await api.execute(authorization,receipt:receipt,cascadeConfirmed:true);_ = try await api.status(receipt);XCTAssertEqual(calls,2)
    }
}
