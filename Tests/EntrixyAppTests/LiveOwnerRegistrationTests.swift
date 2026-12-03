import XCTest
import CryptoKit
import EntrixyCore
@testable import Entrixy

private final class LiveRegistrationStorage: StateStorage {
    var state: SavedState
    init(_ state: SavedState) { self.state = state }
    func load() throws -> SavedState? { state }
    func save(_ state: SavedState) throws { self.state = state }
}

/// Real HTTPS and production routing. All identities and objects are disposable.
/// The virtual-controller audit exchanges signed messages with a test-only peer;
/// it never reaches physical hardware, phone calls or notifications.
@MainActor final class LiveOwnerRegistrationTests: XCTestCase {
    private func eventually(_ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds:100_000_000)
        }
        return condition()
    }
    private func cleanSyntheticOwner(_ model: AppModel, server: String) async {
        for key in model.owners.first(where:{ $0.server == server })?.issuedKeys ?? [] where key.state != .revoked {
            await model.revokeOwnerKey(server:server,keyID:key.id)
        }
        for object in model.owners.first(where:{ $0.server == server })?.objects ?? [] {
            await model.deleteOwnerObject(server:server,objectID:object.id)
        }
    }
    func testPendingRecoveryBackupMovesToNewPhoneBeforeRegistrationAndRestoresOriginalPausedKey() async throws {
        let host = "entrixy.com", api = OwnerAPI()
        let router = ServerPrivacyRouter(); defer { router.stop(); ServerSessionPolicy.shared.install({ _ in }) }
        router.update(restricted:false,cellularAuthorized:false)
        let started = await router.start(); XCTAssertTrue(started)
        var original = try OwnerAccount(server:host)
        try original.prepareResumableRegistration()
        original.credentials = original.registrationReservation
        original.registrationReservation = nil; original.registrationPhase = nil
        let credentials = try XCTUnwrap(original.credentials)
        var object = try OwnerObject(masterKey:original.masterKey,label:"Synthetic recovery backup",kind:"call",phone:"+12025550123")
        object.numberID = 7; object.pending = nil; object.available = true
        original.objects = [object]
        var key = try OwnerIssuedKey(owner:original,label:"Original paused recovery guest",numberIDs:[7],welcome:"Original recovery welcome",nativeOnly:false,confirmation:true)
        key.keyID = 21; key.pending = nil; key.state = .paused
        original.issuedKeys = [key]
        let link = try GuestInvite.parse(key.link(server:host,masterKey:original.masterKey,allowPaused:true).absoluteString)
        var pending = original; pending.recoveryPlan = try OwnerRecoveryPlan(owner:original)
        let sourceStore = LiveRegistrationStorage(SavedState(identity:GuestCrypto.randomBytes(count:32),guests:[],owners:[pending]))
        let source = AppModel(storage:sourceStore); defer { source.suspend() }
        let encrypted = try await BackupManager(app:source,refreshAfterRestore:false).export(password:"synthetic-recovery-password")
        source.suspend()
        let identity = GuestCrypto.randomBytes(count:32)
        let targetStore = LiveRegistrationStorage(SavedState(identity:identity,guests:[]))
        let target = AppModel(storage:targetStore); defer { target.suspend() }
        func cleanActualSyntheticRows() async throws {
            let snapshot: OwnerSnapshot
            do { snapshot = try OwnerSnapshot.decode(await api.sync(server:host,credentials:credentials,fingerprint:target.backupFingerprint(server:host))) }
            catch let failure as OwnerAPI.Failure where failure.status == 401 && failure.code == "auth" { return }
            for row in snapshot.keyRows where (row["enabled"] as? Int) == 1 {
                let body = try JSONSerialization.data(withJSONObject:["id":try OwnerObject.replyID(row["id"])])
                _ = try await api.mutate(server:host,credentials:credentials,fingerprint:target.backupFingerprint(server:host),operation:.keyRevoke,body:body)
            }
            for row in snapshot.rows {
                let body = try JSONSerialization.data(withJSONObject:["id":try OwnerObject.replyID(row["id"])])
                _ = try await api.mutate(server:host,credentials:credentials,fingerprint:target.backupFingerprint(server:host),operation:.delete,body:body)
            }
        }
        do {
            let manager = BackupManager(app:target,refreshAfterRestore:false)
            try await manager.inspect(encrypted,password:"synthetic-recovery-password")
            await manager.restore()
            if let held = targetStore.state.pendingRestore {
                // A real read-only preflight can lose its network response.
                // Verify the required durable stop before ONE explicit user
                // continuation; no implicit retry or relaxed final state.
                guard manager.message == BackupManager.restoreFailureMessage(URLError(.timedOut)) else {
                    XCTFail("Restore stopped for an unexpected non-network reason")
                    throw BackupFailure.invalidPayload
                }
                XCTAssertFalse(held.preflightDone)
                XCTAssertTrue(held.restoredOwners.isEmpty && held.restoredGuests.isEmpty)
                XCTAssertTrue(target.owners.isEmpty && target.guests.isEmpty)
                XCTAssertEqual(targetStore.state.identity,identity)
                XCTAssertTrue(held.payload.owners.first == pending,"The original frozen access must remain unchanged")
                print("LIVE_BACKUP_PREFLIGHT_NETWORK_STOP source preserved; explicit continuations=1")
                await manager.restore()
            }
            XCTAssertTrue(targetStore.state.pendingRestore == nil,"Restore must finish after the explicit continuation")
            XCTAssertTrue(target.owners.first?.recoveryPlan == pending.recoveryPlan,"Frozen recovery plan must survive the move")
            let stillAbsent = try await api.registrationReservationIsAbsent(server:host,credentials:credentials)
            XCTAssertTrue(stillAbsent,"Backup transfer must not register or bind a missing host")
            let completed = await target.ownerRecovery.run(server:host,confirmed:true)
            XCTAssertTrue(completed)
            let restored = try XCTUnwrap(target.owners.first)
            XCTAssertEqual(targetStore.state.identity,identity)
            XCTAssertEqual(restored.credentials,original.credentials); XCTAssertEqual(restored.masterKey,original.masterKey)
            XCTAssertEqual(try restored.recoveryArchives?.last?.sourceOwner(),original)
            XCTAssertEqual(restored.issuedKeys?.first?.state,.paused)
            let restoredKey = try XCTUnwrap(restored.issuedKeys?.first)
            let before = try key.secrets(masterKey:original.masterKey), after = try restoredKey.secrets(masterKey:restored.masterKey)
            XCTAssertEqual(after.userKey,before.userKey); XCTAssertEqual(after.bundleKey,before.bundleKey)
            let guestAPI = GuestAPI(), fingerprint = GuestCrypto.hash(GuestCrypto.randomBytes(count:32))
            try await guestAPI.bind(invite:link,fingerprint:fingerprint)
            do { _ = try await guestAPI.bundle(invite:link,fingerprint:fingerprint); XCTFail("Recovered paused key became usable") }
            catch let failure as GuestAPI.Failure { XCTAssertEqual(failure.status,403); XCTAssertEqual(failure.code,"paused") }
            await target.setOwnerKeyMode(server:host,keyID:key.id,paused:false)
            XCTAssertEqual(target.owners.first?.issuedKeys?.first?.state,.active)
            let bundle = try await guestAPI.bundle(invite:link,fingerprint:fingerprint)
            let contents = try JSONSerialization.jsonObject(with:bundle) as! [String:Any]
            XCTAssertEqual(contents["welcome"] as? String,"Original recovery welcome")
            let snapshot = try await guestAPI.snapshot(invite:link,fingerprint:fingerprint)
            XCTAssertEqual(try GuestObjects.decode(bundle:bundle,snapshot:snapshot).first?.label,"Synthetic recovery backup")
            XCTAssertEqual(sourceStore.state.owners,[pending])
            try await cleanActualSyntheticRows()
        } catch {
            let original = error
            do { try await cleanActualSyntheticRows() }
            catch { print("SYNTHETIC_RECOVERY_CLEANUP_FAILURE domain=\((error as NSError).domain); code=\((error as NSError).code)") }
            throw original
        }
    }
    private func geoRouteProof(_ template:AutomationTemplate) throws -> AutomationReadiness {
        let now = Date(); var runtime = AutomationRuntime(sessionStarted:now.timeIntervalSince1970-60)
        var proof:AutomationReadiness?
        for (i,distance) in [120.0,90,60,40,20].enumerated() {
            let time = now.addingTimeInterval(Double(i*10-40))
            runtime.receive(AutomationLocationFix(latitude:distance/111320,longitude:0,accuracyM:5,timestampMS:Int64(time.timeIntervalSince1970*1000)))
            proof = runtime.evaluate(key:"route",template:template,date:time)
        }
        return try XCTUnwrap(proof)
    }
    private func verifyVirtualControllerRoundTrip(_ model:AppModel,server host:String) async throws {
        let created = await model.createOwnerObject(server:host,label:"Isolated virtual socket audit",kind:"device",phone:"",url:"",secret:"",claimCode:"",registerDevice:true)
        XCTAssertTrue(created)
        let original = try XCTUnwrap(model.owners.first?.objects?.first)
        _ = try model.ownerSocketBindingCode(server:host,objectID:original.id)
        let owner = try XCTUnwrap(model.owners.first)
        let object = try XCTUnwrap(owner.objects?.first)
        let credentials = try XCTUnwrap(model.ownerDeviceCredentials(server:host,objectID:object.id))
        let number = try XCTUnwrap(object.numberID)
        let secret = try GuestCrypto.decrypt(key:owner.masterKey,envelope:try XCTUnwrap(object.wrappedSocketSecret))
        model.ownerControl.resume()
        let ready = await eventually { model.ownerControl.readyForTap(server:host) }; XCTAssertTrue(ready)
        XCTAssertEqual(model.objectAvailability(.owned(owner,object)),.offline)
        let session = URLSession(configuration:.ephemeral)
        defer { session.invalidateAndCancel() }
        // This controller exists only in this test, under its freshly created
        // owner. It has no hardware, relay or access to any user's identity.
        let socket = session.webSocketTask(with:URL(string:"wss://entrixy.com/ws")!)
        socket.resume(); defer { socket.cancel(with:.normalClosure,reason:nil) }
        let deadline = Task {
            do { try await Task.sleep(nanoseconds:30_000_000_000) } catch { return }
            socket.cancel(with:.goingAway,reason:nil)
        }
        defer { deadline.cancel() }
        func send(_ value:[String:Any]) async throws {
            let bytes = try JSONSerialization.data(withJSONObject:value,options:.sortedKeys)
            try await socket.send(.string(String(decoding:bytes,as:UTF8.self)))
        }
        func receive(_ expected:String) async throws -> [String:Any] {
            for _ in 0..<12 {
                let frame = try await socket.receive()
                guard case let .string(text) = frame,
                      let value = try JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any] else {
                    throw GuestCrypto.Failure.invalidEnvelope
                }
                if value["type"] as? String == expected { return value }
                if value["type"] as? String == "error" { throw GuestCrypto.Failure.invalidEnvelope }
            }
            throw GuestCrypto.Failure.invalidEnvelope
        }
        try await send(["type":"device_hello","device_key":credentials.key,"device_secret":credentials.secret,"e2ee":true])
        _ = try await receive("device_ok")
        let online = await eventually { model.ownerControl.onlineDevices[host]?.contains(credentials.deviceID) == true }
        XCTAssertTrue(online); XCTAssertEqual(model.objectAvailability(.owned(owner,object)),.ready)
        let intent = try XCTUnwrap(model.ownerActionIntent(server:host,objectID:object.id))
        XCTAssertEqual(intent.action,.open)
        await model.execute(intent)
        let request = try await receive("sock_challenge_req")
        XCTAssertEqual(request["number_id"] as? Int,number)
        let command = try XCTUnwrap(request["command_id"] as? String)
        let nonce = GuestCrypto.randomBytes(count:16)
        try await send(["type":"sock_challenge","command_id":command,"nonce":nonce.base64EncodedString()])
        let fire = try await receive("sock_fire")
        XCTAssertEqual(fire["command_id"] as? String,command)
        XCTAssertEqual(fire["nonce"] as? String,nonce.base64EncodedString())
        let expected = Data(HMAC<SHA256>.authenticationCode(for:nonce,using:SymmetricKey(data:secret)).prefix(16))
        XCTAssertEqual(fire["proof"] as? String,expected.base64EncodedString())
        let result = "Verified isolated virtual-controller response"
        try await send(["type":"device_status","command_id":command,"message":result,"level":"success","final":true])
        let completed = await eventually { model.journal.first?.result == result }
        XCTAssertTrue(completed); XCTAssertEqual(model.journal.first?.level,"success")
        XCTAssertEqual(model.journal.count,1)
        let target = ObjectReference.owned(server:host,objectID:object.id)
        let context = try model.automationContext(.object(target))
        var template = context.template
        template.geoEnabled = true; template.geoMode = "route"; template.geoLat = 0; template.geoLon = 0
        template.corridors = [[AutomationGeoPoint(lat:160/111320,lon:0),AutomationGeoPoint(lat:0,lon:0)]]
        XCTAssertTrue(model.saveAutomation(context,template:template))
        model.enterBackground()
        model.ownerControl.suspend() // Simulate the read link lost during OS suspension.
        let backgroundEntry = CatalogObject.owned(model.owners[0],try XCTUnwrap(model.owners[0].objects?.first))
        let scope = try XCTUnwrap(model.beginBackgroundAutomatic(backgroundEntry,readiness:geoRouteProof(template),duration:20))
        let reconnected = await model.prepareBackgroundRelay(backgroundEntry,scopeID:scope)
        XCTAssertTrue(reconnected); XCTAssertFalse(model.canManageGuestAccess)
        XCTAssertNil(model.ownerActionIntent(server:host,objectID:object.id))
        // A newly delivered route fix is required AFTER reconnect, rather than
        // weakening the two-second freshness of the original arrival.
        let proof = try geoRouteProof(template)
        let backgroundAction = Task { @MainActor in await model.performAutomaticAction(backgroundEntry,readiness:proof) }
        let backgroundRequest = try await receive("sock_challenge_req")
        let backgroundCommand = try XCTUnwrap(backgroundRequest["command_id"] as? String)
        XCTAssertNotEqual(backgroundCommand,command)
        let backgroundNonce = GuestCrypto.randomBytes(count:16)
        try await send(["type":"sock_challenge","command_id":backgroundCommand,"nonce":backgroundNonce.base64EncodedString()])
        let backgroundFire = try await receive("sock_fire")
        let backgroundProof = Data(HMAC<SHA256>.authenticationCode(for:backgroundNonce,using:SymmetricKey(data:secret)).prefix(16))
        XCTAssertEqual(backgroundFire["command_id"] as? String,backgroundCommand)
        XCTAssertEqual(backgroundFire["nonce"] as? String,backgroundNonce.base64EncodedString())
        XCTAssertEqual(backgroundFire["proof"] as? String,backgroundProof.base64EncodedString())
        let backgroundResult = "Verified isolated background GEO response"
        try await send(["type":"device_status","command_id":backgroundCommand,"message":backgroundResult,"level":"success","final":true])
        await backgroundAction.value
        XCTAssertEqual(model.journal.count,2)
        XCTAssertEqual(model.journal.first?.who,ProductText.string("journal_who_geo"))
        XCTAssertEqual(model.journal.first?.result,backgroundResult)
        model.endBackgroundAutomatic(scope)
        await model.performAutomaticAction(backgroundEntry,readiness:try geoRouteProof(template))
        XCTAssertEqual(model.journal.count,2,"An expired scope cannot replay the arrival")
        await model.resume()
        socket.cancel(with:.normalClosure,reason:nil)
        let offline = await eventually { model.ownerControl.readyForTap(server:host) && model.ownerControl.onlineDevices[host]?.contains(credentials.deviceID) != true }
        XCTAssertTrue(offline); XCTAssertEqual(model.objectAvailability(.owned(owner,object)),.offline)
        await model.deleteOwnerObject(server:host,objectID:object.id)
        XCTAssertTrue(model.owners.first?.objects?.isEmpty == true)
    }

    func testRealOwnerAndGuestKeyLifecycleAcrossHTTPSWebSocketRelaunchAndEncryptedBackup() async throws {
        let host = "entrixy.com"
        let router = ServerPrivacyRouter(); defer { router.stop(); ServerSessionPolicy.shared.install({ _ in }) }
        router.update(restricted:false,cellularAuthorized:false)
        let started = await router.start(); XCTAssertTrue(started)
        let ownerStore = LiveRegistrationStorage(SavedState(identity:GuestCrypto.randomBytes(count:32),guests:[]))
        let owner = AppModel(storage:ownerStore); defer { owner.suspend() }
        let guestStore = LiveRegistrationStorage(SavedState(identity:GuestCrypto.randomBytes(count:32),guests:[]))
        let guest = AppModel(storage:guestStore); defer { guest.suspend() }
        let recipientStore = LiveRegistrationStorage(SavedState(identity:GuestCrypto.randomBytes(count:32),guests:[]))
        let recipient = AppModel(storage:recipientStore); defer { recipient.suspend() }
        var phase = "registration"
        do {
            let connected = await owner.ensureOwnerAccess(server:host); XCTAssertTrue(connected)
            // Real host_ok is required: HTTP registration alone concealed the
            // binary WebSocket hello defect on physical iPhones. No actuation.
            owner.ownerControl.resume()
            let socketReady = await eventually { owner.ownerControl.readyForTap(server:host) }
            XCTAssertTrue(socketReady, "Owner WebSocket must authenticate with the actual server")
            let created = await owner.createOwnerObject(server:host,label:"iOS live key audit",kind:"call",phone:"+12025550123",url:"",secret:"",claimCode:"")
            XCTAssertTrue(created)
            let object = try XCTUnwrap(owner.owners.first?.objects?.first)
            let number = try XCTUnwrap(object.numberID)
            let parentRights = try KeyObjectAccess(nativeOnly:false,depth:2,pool:3)
            let issued = await owner.createOwnerKey(server:host,label:"Synthetic audit guest",numberIDs:[number],welcome:"Original audit welcome",nativeOnly:false,confirmation:true,access:[number:parentRights])
            XCTAssertTrue(issued)
            let account = try XCTUnwrap(owner.owners.first)
            let key = try XCTUnwrap(account.issuedKeys?.first)
            let link = try key.link(server:host,masterKey:account.masterKey).absoluteString
            phase = "initial-guest-import"
            let imported = await guest.add(link); XCTAssertTrue(imported)
            let received = try XCTUnwrap(guest.guests.first)
            XCTAssertNotNil(received.checkedAt)
            XCTAssertEqual(received.objects.first?.label,"iOS live key audit")
            XCTAssertEqual(received.welcome,"Original audit welcome")
            let manager = BackupManager(app:guest,refreshAfterRestore:false)
            let encrypted = try await manager.export(password:"synthetic-audit-password")
            let payload = try JSONDecoder().decode(IOSBackupPayload.self,from:BackupEnvelope.open(encrypted,password:"synthetic-audit-password"))
            XCTAssertTrue(payload.guests.first?.invite == received.invite)
            XCTAssertEqual(payload.guests.first?.objects,received.objects)
            // Exercise all three production participants: sender, recipient,
            // and owner. A link alone must never substitute for owner approval.
            let childRights = try KeyObjectAccess(nativeOnly:false,depth:1,pool:1)
            phase = "onward-delegation"
            let transferID = await guest.passManager.create(label:"Synthetic onward guest",welcome:"Audit onward welcome",objects:[received.id:[number:childRights]])
            let passedID = try XCTUnwrap(transferID)
            let passed = try XCTUnwrap(guest.passedAccess.first(where:{ $0.id == passedID }))
            let transferLink = try XCTUnwrap(passed.link)
            await recipient.delegationInbox.inspect(transferLink.url)
            XCTAssertNotNil(recipient.delegationInbox.preview)
            await recipient.delegationInbox.accept()
            XCTAssertTrue(recipient.delegations.first?.sent == true)
            XCTAssertTrue(recipient.guests.isEmpty)
            // The sender and recipient also process real socket updates.
            // Wait for their current reads before issuing these ONE explicit
            // checks; neither guard may silently discard the test's request.
            let senderReadIdle = await eventually { !guest.passManager.busy && !guest.busy }
            XCTAssertTrue(senderReadIdle,"The sender's existing delegation read must finish")
            await guest.passManager.reload()
            await owner.refreshOwners()
            let recipientReadIdle = await eventually { !recipient.delegationInbox.busy && !recipient.busy }
            XCTAssertTrue(recipientReadIdle,"The recipient's existing delivery read must finish")
            await recipient.delegationInbox.check(transferLink.id)
            await recipient.refresh()
            let onwardReady = await eventually { recipient.guests.first?.objects.first?.label == "iOS live key audit" }
            XCTAssertTrue(onwardReady,"Actual onward access must arrive: senderBusy=\(guest.passManager.busy), ownerBusy=\(owner.ownerBusy), recipientBusy=\(recipient.delegationInbox.busy), pendingParts=\(recipient.delegations.reduce(0) { $0 + $1.parts.count }), senderMessage=\(guest.passManager.message ?? "none"), recipientMessage=\(recipient.delegationInbox.message ?? "none")")
            let onward = try XCTUnwrap(recipient.guests.first)
            XCTAssertEqual(onward.objects.first?.label,"iOS live key audit")
            XCTAssertTrue(recipient.receivedDelegations.contains(where:{ $0.id == transferLink.id }))
            XCTAssertEqual(onward.incomingDepth,1)
            phase = "rename"
            let renamed = await owner.renameOwnerObject(server:host,objectID:object.id,label:"iOS live renamed",preset:2)
            XCTAssertTrue(renamed)
            let refreshStart = Date()
            let alreadyRefreshing = guest.busy
            phase = "rename-refresh"
            await guest.refresh()
            if let transport = guest.guestRefreshFailureForTesting {
                // A failed read must keep the original access and let the
                // production watcher reconnect. Do not call refresh again or
                // retry rename; require actual fresh authenticated WSS data.
                XCTAssertEqual(transport,"NSPOSIXErrorDomain:57; taskCancelled=false")
                XCTAssertFalse(alreadyRefreshing)
                XCTAssertEqual(guest.guests.first?.invite,received.invite)
                XCTAssertTrue(guest.journal.isEmpty)
                let recovered = await eventually {
                    guest.connection(for:received.id) == .connected &&
                    guest.guests.first?.objects.first?.label == "iOS live renamed" &&
                    (guest.guests.first?.checkedAt ?? .distantPast) >= refreshStart
                }
                XCTAssertTrue(recovered,"Production WSS reconnect did not recover the failed read: \(transport)")
                print("LIVE_GUEST_READ_RECOVERY observed ENOTCONN; authenticated fresh WSS=\(recovered); test resubmissions=0")
            }
            XCTAssertEqual(guest.guests.first?.objects.first?.label,"iOS live renamed",
                "Guest retained stale metadata; alreadyRefreshing=\(alreadyRefreshing), busy=\(guest.busy), refreshedAfterRename=\((guest.guests.first?.checkedAt ?? .distantPast) >= refreshStart), connection=\(guest.connection(for:received.id)), transport=\(guest.guestRefreshFailureForTesting ?? "none")")
            // Distinguish a rejected/stale owner update from a stale guest view.
            // These are authenticated read-only checks, not a retry of rename.
            let updatedOwner = try XCTUnwrap(owner.owners.first)
            let updatedObject = try XCTUnwrap(updatedOwner.objects?.first(where:{ $0.id == object.id }))
            XCTAssertNil(updatedObject.pending,"Rename acknowledgement must reconcile with the owner snapshot")
            XCTAssertEqual(try updatedObject.metadata(masterKey:updatedOwner.masterKey)["label"] as? String,"iOS live renamed")
            let fp = GuestCrypto.hash(guestStore.state.identity + Data(host.utf8))
            phase = "independent-bundle-read"
            let freshBundle = try await GuestAPI().bundle(invite:received.invite,fingerprint:fp)
            phase = "independent-snapshot-read"
            let freshSnapshot = try await GuestAPI().snapshot(invite:received.invite,fingerprint:fp)
            XCTAssertEqual(try GuestObjects.decode(bundle:freshBundle,snapshot:freshSnapshot).first?.label,"iOS live renamed","Fresh server snapshot must contain the committed rename")
            phase = "key-edit"
            let edited = await owner.editOwnerKey(server:host,keyID:key.id,label:"Synthetic audit guest",numberIDs:[number],welcome:"Updated audit welcome",confirmation:true)
            XCTAssertTrue(edited)
            await guest.refresh()
            XCTAssertEqual(guest.guests.first?.welcome,"Updated audit welcome")
            XCTAssertTrue(guest.guests.first?.invite == received.invite)
            phase = "pause"
            await owner.setOwnerKeyMode(server:host,keyID:key.id,paused:true)
            XCTAssertEqual(owner.owners.first?.issuedKeys?.first?.state,.paused)
            let onwardFingerprint = GuestCrypto.hash(recipientStore.state.identity + Data(host.utf8))
            do {
                _ = try await GuestAPI().bundle(invite:onward.invite,fingerprint:onwardFingerprint)
                XCTFail("A descendant bypassed its parent's pause")
            } catch let error as GuestAPI.Failure {
                XCTAssertEqual(error.status,403)
                XCTAssertEqual(error.code,"paused")
            }
            let paused = await eventually { guest.guests.first?.paused == true }
            XCTAssertTrue(paused,"Existing guest must receive the actual server pause event")
            guest.suspend()
            phase = "relaunch-paused"
            let reopened = AppModel(storage:guestStore); defer { reopened.suspend() }
            await reopened.refresh()
            XCTAssertEqual(reopened.guests.first?.id,received.id)
            let stillPaused = await eventually { reopened.guests.first?.paused == true }
            XCTAssertTrue(stillPaused,"A paused key must remain paused after relaunch")
            phase = "resume"
            await owner.setOwnerKeyMode(server:host,keyID:key.id,paused:false)
            XCTAssertEqual(owner.owners.first?.issuedKeys?.first?.state,.active)
            await reopened.refresh()
            XCTAssertEqual(reopened.guests.first?.paused,false)
            XCTAssertEqual(reopened.guests.first?.objects.first?.label,"iOS live renamed")
            let current = try XCTUnwrap(owner.owners.first)
            let currentKey = try XCTUnwrap(current.issuedKeys?.first)
            XCTAssertTrue(try currentKey.link(server:host,masterKey:current.masterKey).absoluteString == link)
            let latestBackup = BackupManager(app:reopened,refreshAfterRestore:false)
            let latestEncrypted = try await latestBackup.export(password:"synthetic-audit-password")
            let latestPayload = try JSONDecoder().decode(IOSBackupPayload.self,
                from:BackupEnvelope.open(latestEncrypted,password:"synthetic-audit-password"))
            XCTAssertTrue(latestPayload.passedAccess?.first?.secret == passed.secret)
            XCTAssertTrue(latestPayload.passedAccess?.first?.group == passed.group)
            // Restore the actual encrypted guest backup onto another synthetic
            // phone identity. This uses the production signed device-move API.
            reopened.suspend()
            let restoreIdentity = GuestCrypto.randomBytes(count:32)
            let targetStore = LiveRegistrationStorage(SavedState(identity:restoreIdentity,guests:[]))
            let target = AppModel(storage:targetStore); defer { target.suspend() }
            let restore = BackupManager(app:target)
            phase = "backup-restore"
            try await restore.inspect(latestEncrypted,password:"synthetic-audit-password")
            XCTAssertNotNil(restore.preview)
            await restore.restore()
            XCTAssertNil(target.backupPlan())
            XCTAssertTrue(targetStore.state.identity == restoreIdentity)
            XCTAssertTrue(target.guests.first?.invite == received.invite)
            XCTAssertTrue(target.passedAccess.first?.secret == passed.secret)
            XCTAssertTrue(target.passedAccess.first?.group == passed.group)
            let targetIdle = await eventually { !target.busy && !target.ownerBusy }
            XCTAssertTrue(targetIdle,"Post-restore synchronization must finish before another refresh")
            await target.refresh()
            let refreshedBackup = await eventually {
                target.guests.first?.objects.first?.label == "iOS live renamed"
                    && target.guests.first?.welcome == "Updated audit welcome"
            }
            XCTAssertTrue(refreshedBackup,"Restored access must refresh current encrypted metadata; transport=\(target.guestRefreshFailureForTesting ?? "none"); foreground=\(target.isForeground); busy=\(target.busy)")
            await target.passManager.reload()
            let managementReady = await eventually {
                !target.passManager.busy && target.passManager.snapshots[received.id] != nil
            }
            XCTAssertTrue(managementReady,"The restored sender must read actual delegation state")
            XCTAssertNil(target.passManager.message)
            XCTAssertTrue(target.passedAccess.first?.link?.url == transferLink.url,
                "Restoring must preserve the existing onward link instead of creating another")
            let oldFingerprint = GuestCrypto.hash(guestStore.state.identity + Data(host.utf8))
            do {
                _ = try await GuestAPI().bundle(invite:received.invite,fingerprint:oldFingerprint)
                XCTFail("The old device retained access after a completed backup move")
            } catch let error as GuestAPI.Failure {
                // key_bundle deliberately returns404 when guest_auth rejects
                // the former device's signature; it does not reveal the key.
                XCTAssertEqual(error.status,404)
                XCTAssertEqual(error.code,"not_found")
            }
            // Both current devices must still have valid credentials directly
            // before revocation; an earlier authentication failure is not proof
            // that cascading revocation works.
            _ = try await GuestAPI().bundle(invite:onward.invite,fingerprint:onwardFingerprint)
            let fingerprint = GuestCrypto.hash(targetStore.state.identity + Data(host.utf8))
            _ = try await GuestAPI().bundle(invite:received.invite,fingerprint:fingerprint)
            let ownerCredentials = try XCTUnwrap(owner.owners.first?.credentials)
            let ownerFingerprint = try owner.backupFingerprint(server:host)
            let beforeRevoke = try OwnerSnapshot.decode(await OwnerAPI().sync(server:host,credentials:ownerCredentials,fingerprint:ownerFingerprint))
            let rootID = try XCTUnwrap(key.keyID)
            XCTAssertEqual(beforeRevoke.keyRows.count,2,"The synthetic owner must contain exactly the tested parent and descendant")
            XCTAssertTrue(beforeRevoke.keyRows.contains { ($0["id"] as? Int) == rootID })
            XCTAssertEqual(beforeRevoke.keyRows.filter { ($0["parent_key_id"] as? Int) == rootID }.count,1)
            phase = "revoke"
            await owner.revokeOwnerKey(server:host,keyID:key.id)
            XCTAssertEqual(owner.owners.first?.issuedKeys?.first?.state,.revoked)
            let afterRevoke = try OwnerSnapshot.decode(await OwnerAPI().sync(server:host,credentials:ownerCredentials,fingerprint:ownerFingerprint))
            XCTAssertTrue(afterRevoke.keyRows.isEmpty,"Revocation must actually remove both rows, not merely fail guest authentication")
            // key_revoke_tree deletes the root and descendants. key_bundle
            // deliberately hides removed rows with404/not_found, not403/disabled.
            do {
                _ = try await GuestAPI().bundle(invite:onward.invite,fingerprint:onwardFingerprint)
                XCTFail("A descendant retained access after revoking the parent key")
            } catch let error as GuestAPI.Failure {
                XCTAssertEqual(error.status,404)
                XCTAssertEqual(error.code,"not_found")
            }
            do {
                _ = try await GuestAPI().bundle(invite:received.invite,fingerprint:fingerprint)
                XCTFail("Revoked key was accepted by the actual server")
            } catch let error as GuestAPI.Failure {
                XCTAssertEqual(error.status,404)
                XCTAssertEqual(error.code,"not_found")
            }
            await target.refresh()
            XCTAssertEqual(target.guests.first?.id,received.id)
            await owner.deleteOwnerObject(server:host,objectID:object.id)
            XCTAssertTrue(owner.owners.first?.objects?.isEmpty == true)
            XCTAssertTrue(owner.journal.isEmpty && guest.journal.isEmpty && recipient.journal.isEmpty,
                "Key management and synchronization must not create fake action history")
            phase = "virtual-controller-roundtrip"
            try await verifyVirtualControllerRoundTrip(owner,server:host)
        } catch {
            let diagnostic = error as NSError
            print("LIVE_KEY_LIFECYCLE_FAILURE phase=\(phase); domain=\(diagnostic.domain); code=\(diagnostic.code); taskCancelled=\(Task.isCancelled)")
            await cleanSyntheticOwner(owner,server:host)
            throw error
        }
    }
    func testRealAndroidOwnerAndGuestBackupClaimsAndRefreshesOriginalEncryptedObject() async throws {
        let host = "entrixy.com", seed = GuestCrypto.hash(GuestCrypto.randomBytes(count:32))
        let router = ServerPrivacyRouter(); defer { router.stop(); ServerSessionPolicy.shared.install({ _ in }) }
        router.update(restricted:false,cellularAuthorized:false)
        let started = await router.start(); XCTAssertTrue(started)
        let api = OwnerAPI()
        let credentials = try await api.register(server:host,accessCode:"")
        let masterKey = GuestCrypto.randomBytes(count:32)
        let androidFingerprint = try MigrationFingerprint.android(seed:seed,server:host)
        let identity = GuestCrypto.randomBytes(count:32)
        let targetFingerprint = try MigrationFingerprint.ios(identity:identity,server:host)
        var createdNumber: Int?
        var createdKey: Int?
        do {
            let object = try OwnerObject(masterKey:masterKey,label:"Android backup audit",kind:"call",phone:"+12025550123",url:"",secret:"",claimCode:"")
            let response = try await api.mutate(server:host,credentials:credentials,
                fingerprint:androidFingerprint,operation:.create,body:object.request())
            let reply = try JSONSerialization.jsonObject(with:response) as? [String:Any]
            let number = try OwnerObject.replyID(reply?["id"])
            createdNumber = number
            var account = try OwnerAccount(importing:host,masterKey:masterKey,credentials:credentials)
            var existing = object
            existing.numberID = number; existing.pending = nil; existing.available = true
            account.objects = [existing]
            let issued = try OwnerIssuedKey(owner:account,label:"Android backup received key",numberIDs:[number],welcome:"Android backup welcome",nativeOnly:false,confirmation:true)
            let keyReply = try await api.mutate(server:host,credentials:credentials,
                fingerprint:androidFingerprint,operation:.keyCreate,body:issued.request(masterKey:masterKey))
            let keyJSON = try JSONSerialization.jsonObject(with:keyReply) as? [String:Any]
            createdKey = try OwnerObject.replyID(keyJSON?["id"])
            let material = try issued.secrets(masterKey:masterKey)
            let invitation = try GuestInvite.parse("https://\(host)/key#\(material.userKey)\(GuestCrypto.base64URL(material.bundleKey))")
            try await GuestAPI().bind(invite:invitation,fingerprint:androidFingerprint)
            let guestRows = try JSONSerialization.data(withJSONObject:[["id":3,"host":host,"key":material.userKey,"label":"Android received key"]])
            let rows: [[String:Any]] = [["id":number,"host":host,"type":"call","phone":"+12025550123"]]
            let values: [String:String] = ["backup_src_seed":seed,"backup_server_host":host,
                "device_id":credentials.deviceID,"device_secret":credentials.deviceSecret,
                "e2ee_master_key":GuestCrypto.base64URL(masterKey),
                "host_numbers":String(decoding:try JSONSerialization.data(withJSONObject:rows),as:UTF8.self),
                "e2ee_obj_\(number)":object.wrappedKey,"e2ee_obj_blob_\(number)":object.cipher,
                "guest_keys":String(decoding:guestRows,as:UTF8.self),
                "e2ee_in_guest_3":try GuestCrypto.encrypt(key:masterKey,plaintext:material.bundleKey)]
            let entries = values.mapValues { ["t":"s","v":$0] }
            let archive = try JSONSerialization.data(withJSONObject:["app":"entrixy","ver":1,"created":Int(Date().timeIntervalSince1970),"device":"Synthetic Android","count":entries.count,"entries":entries])
            let encrypted = try BackupEnvelope.seal(archive,password:"synthetic-android-password")
            let storage = LiveRegistrationStorage(SavedState(identity:identity,guests:[]))
            let target = AppModel(storage:storage); defer { target.suspend() }
            let manager = BackupManager(app:target,refreshAfterRestore:false)
            try await manager.inspect(encrypted,password:"synthetic-android-password")
            XCTAssertTrue(manager.preview?.owners.first?.credentials == credentials)
            await manager.restore()
            XCTAssertNil(target.backupPlan(),manager.message ?? "No restore result")
            XCTAssertEqual(storage.state.identity,identity)
            XCTAssertEqual(target.owners.first?.masterKey,masterKey)
            XCTAssertEqual(target.owners.first?.objects?.first?.wrappedKey,object.wrappedKey)
            await target.refreshOwners()
            let restored = try XCTUnwrap(target.owners.first?.objects?.first)
            XCTAssertEqual(restored.numberID,number)
            XCTAssertEqual(try restored.metadata(masterKey:masterKey)["label"] as? String,"Android backup audit")
            XCTAssertTrue(target.guests.first?.invite == invitation)
            await target.refresh()
            let guestReady = await eventually {
                target.guests.first?.objects.first?.label == "Android backup audit"
                    && target.guests.first?.welcome == "Android backup welcome"
            }
            XCTAssertTrue(guestReady,"Android guest backup must read the real current encrypted bundle and metadata")
            _ = try await GuestAPI().bundle(invite:invitation,fingerprint:targetFingerprint)
            do {
                _ = try await GuestAPI().bundle(invite:invitation,fingerprint:androidFingerprint)
                XCTFail("Former Android binding still works after iPhone restore")
            } catch let error as GuestAPI.Failure {
                XCTAssertEqual(error.status,404); XCTAssertEqual(error.code,"not_found")
            }
            let revoke = try JSONSerialization.data(withJSONObject:["id":try XCTUnwrap(createdKey)])
            _ = try await api.mutate(server:host,credentials:credentials,
                fingerprint:targetFingerprint,operation:.keyRevoke,body:revoke)
            await target.deleteOwnerObject(server:host,objectID:restored.id)
            XCTAssertTrue(target.owners.first?.objects?.isEmpty == true)
        } catch {
            if let key = createdKey {
                let body = try JSONSerialization.data(withJSONObject:["id":key])
                for fingerprint in [targetFingerprint,androidFingerprint] {
                    _ = try? await api.mutate(server:host,credentials:credentials,
                        fingerprint:fingerprint,operation:.keyRevoke,body:body)
                }
            }
            if let number = createdNumber {
                let body = try JSONSerialization.data(withJSONObject:["id":number])
                // A failed move may have committed remotely before its reply.
                // Both fingerprints belong solely to this synthetic fixture.
                for fingerprint in [targetFingerprint,androidFingerprint] {
                    _ = try? await api.mutate(server:host,credentials:credentials,
                        fingerprint:fingerprint,operation:.delete,body:body)
                }
            }
            throw error
        }
    }
    func testRealServerResumesTheSameRegistrationAndCreatesThenDeletesATestObject() async throws {
        let router = ServerPrivacyRouter(); defer { router.stop(); ServerSessionPolicy.shared.install({ _ in }) }
        router.update(restricted:false,cellularAuthorized:false)
        let started = await router.start(); XCTAssertTrue(started)
        let api = OwnerAPI()
        let supported = try await api.supportsResumableRegistration(server:"entrixy.com")
        XCTAssertTrue(supported)
        var owner = try OwnerAccount(server:"entrixy.com")
        try owner.prepareResumableRegistration()
        let reservation = try XCTUnwrap(owner.registrationReservation)
        try owner.markRegistrationSent()
        // Receive a real response, deliberately leave only the pre-send state
        // in storage, then reconstruct the app as after a lost reply/relaunch.
        let first = try await api.register(server:owner.server,accessCode:"",accountToken:nil,reservation:reservation)
        XCTAssertTrue(first == reservation)
        let storage = LiveRegistrationStorage(SavedState(identity:Data(repeating:93,count:32),guests:[],owners:[owner]))
        let model = AppModel(storage:storage,ownerAPI:api); defer { model.suspend() }
        let resumed = await model.ensureOwnerAccess(server:owner.server)
        XCTAssertTrue(resumed)
        XCTAssertTrue(storage.state.owners?.first?.credentials == first)
        XCTAssertEqual(storage.state.owners?.first?.masterKey,owner.masterKey)
        XCTAssertEqual(storage.state.identity,Data(repeating:93,count:32))
        let created = await model.createOwnerObject(server:owner.server,label:"iOS registration regression",kind:"call",phone:"+12025550123",url:"",secret:"",claimCode:"")
        XCTAssertTrue(created)
        let object = try XCTUnwrap(model.owners.first?.objects?.first)
        XCTAssertNotNil(object.numberID)
        XCTAssertEqual(try object.metadata(masterKey:owner.masterKey)["label"] as? String,"iOS registration regression")
        await model.deleteOwnerObject(server:owner.server,objectID:object.id)
        XCTAssertTrue(model.owners.first?.objects?.isEmpty == true)
    }
}
