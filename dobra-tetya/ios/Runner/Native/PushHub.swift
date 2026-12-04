import Foundation
import UIKit
import WebKit
import UserNotifications
import FirebaseCore
import FirebaseMessaging
import FirebaseAppCheck
import DeviceCheck

enum PushRoute {
    static func resolve(_ value: String, origin: URL) -> URL? {
        guard OriginPolicy.trusted(origin), let input=URL(string:value,relativeTo:origin)?.absoluteURL,
              OriginPolicy.trusted(input), !OriginPolicy.isLogout(input),
              var parts=URLComponents(url:input,resolvingAgainstBaseURL:false) else { return nil }
        var path=input.path
        if path=="/app" { path="/" }
        else if path.hasPrefix("/app/") { path=String(path.dropFirst(4)) }
        guard path.range(of: #"^/(orders(/[0-9]+)?|chat|wallet|profile|dashboard)?$"#,options:.regularExpression) != nil else { return nil }
        parts.scheme="https"; parts.host=origin.host; parts.port=nil; parts.fragment=nil
        parts.path = origin.host==OriginPolicy.primary.host ? path : "/app"+(path=="/" ? "" : path)
        let allowed: Set<String>=["chat","trip_id","order_id","from"]
        parts.queryItems=parts.queryItems?.filter{allowed.contains($0.name)}
        return parts.url
    }
}

final class PushHub: NSObject, UNUserNotificationCenterDelegate, MessagingDelegate {
    static let shared=PushHub()
    private(set) var configured=false
    private var uid: Int?
    private var origin: URL?
    private var token: String?
    private var binding: PushBinding?
    private var pendingTap: (Int,String)?
    private var identityEpoch=0
    private var tokenReset=PushTokenResetState()
    var navigate: ((URL)->Void)?

    func configure() {
        // Test/simulator builds work without credentials and never connect to Firebase.
        guard !configured, let path=Bundle.main.path(forResource:"GoogleService-Info",ofType:"plist"),
              let options=FirebaseOptions(contentsOfFile:path), options.bundleID==Bundle.main.bundleIdentifier else { return }
        AppCheck.setAppCheckProviderFactory(GatewayAppCheckProviderFactory())
        FirebaseApp.configure(options:options)
        Messaging.messaging().isAutoInitEnabled=false
        Messaging.messaging().delegate=self
        UNUserNotificationCenter.current().delegate=self
        configured=true
    }

    func attach(cookies: WKHTTPCookieStore) {
        if binding==nil { binding=PushBinding(transport:GeoSession(cookies:cookies)) }
    }

    func authenticate(userID: Int, origin: URL) {
        guard configured else { return }
        if uid != nil && uid != userID { logout() }
        uid=userID; self.origin=origin
        if tokenReset.required { resetTokenIfNeeded(); return }
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                guard let self=self,self.uid==userID else { return }
                if self.tokenReset.required { self.resetTokenIfNeeded(); return }
                if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
                    UIApplication.shared.registerForRemoteNotifications()
                    if let token=self.token { self.binding?.authenticate(userID:userID,origin:origin,token:token) }
                }
            }
        }
        if let (owner,path)=pendingTap {
            pendingTap=nil
            if owner==userID,let url=PushRoute.resolve(path,origin:origin){navigate?(url)}
        }
    }

    func requestPermission(completion: @escaping (Bool)->Void = { _ in }) {
        guard configured,let owner=uid else { completion(false); return }
        UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound,.badge]) { granted,_ in
            DispatchQueue.main.async {
                guard self.uid==owner else { completion(false); return }
                if granted {
                    if self.tokenReset.required { self.resetTokenIfNeeded() }
                    else { UIApplication.shared.registerForRemoteNotifications() }
                }
                completion(granted)
            }
        }
    }

    func registered(apnsToken: Data) {
        guard configured,uid != nil,!tokenReset.required else { return }
        Messaging.messaging().apnsToken=apnsToken
        Messaging.messaging().isAutoInitEnabled=true
        refreshRegistrationToken()
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        // A callback queued before logout may contain an old token. Read the current
        // SDK token under the current identity epoch instead of trusting that value.
        DispatchQueue.main.async { [weak self] in self?.refreshRegistrationToken() }
    }
    private func refreshRegistrationToken() {
        guard configured,uid != nil,!tokenReset.required else { return }
        let epoch=identityEpoch
        Messaging.messaging().token { [weak self] token,_ in
            DispatchQueue.main.async {
                guard let self=self,self.identityEpoch==epoch else { return }
                self.accept(token)
            }
        }
    }
    private func accept(_ value: String?) {
        guard !tokenReset.required,let value=value,let uid=uid,let origin=origin else { return }
        token=value; binding?.authenticate(userID:uid,origin:origin,token:value)
    }

    func logout() {
        let hadIdentity=uid != nil || token != nil || UIApplication.shared.isRegisteredForRemoteNotifications
        identityEpoch += 1
        uid=nil; origin=nil; token=nil; pendingTap=nil; binding?.logout()
        UIApplication.shared.unregisterForRemoteNotifications()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        if configured {
            Messaging.messaging().isAutoInitEnabled=false
            if hadIdentity { tokenReset.requireReset() }
            resetTokenIfNeeded()
        }
    }

    private func resetTokenIfNeeded() {
        guard configured,tokenReset.beginReset() else { return }
        Messaging.messaging().deleteToken { [weak self] error in
            DispatchQueue.main.async {
                guard let self=self else { return }
                self.tokenReset.complete(success:error==nil)
                if error==nil,let uid=self.uid,let origin=self.origin { self.authenticate(userID:uid,origin:origin) }
                // A failed reset blocks new registration; the next policy refresh retries.
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions)->Void) {
        DispatchQueue.main.async { [weak self] in
            let owner=Int(String(describing:notification.request.content.userInfo["user_id"] ?? ""))
            // One system banner/sound; no duplicate local notification.
            completionHandler(owner != nil && owner==self?.uid ? [.banner,.sound,.badge] : [])
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping ()->Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self=self else { completionHandler(); return }
            let info=response.notification.request.content.userInfo
            if let owner=Int(String(describing:info["user_id"] ?? "")),let path=info["action_url"] as? String {
                if let uid=self.uid,let origin=self.origin,owner==uid,let url=PushRoute.resolve(path,origin:origin){self.navigate?(url)}
                else if self.uid==nil {self.pendingTap=(owner,path)}
            }
            completionHandler()
        }
    }
}


// Real app/device attestation. Sideload/simulator is not silently trusted via a
// bundled debug credential. Old production endpoints remain until gateway QA.
final class GatewayAppCheckProviderFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        if DCAppAttestService.shared.isSupported { return AppAttestProvider(app: app) }
        return DeviceCheckProvider(app: app)
    }
}

enum GatewayAppCheck {
    static func token(completion: @escaping (String?) -> Void) {
        guard FirebaseApp.app() != nil else { completion(nil); return }
        AppCheck.appCheck().token(forcingRefresh: false) { token, _ in
            DispatchQueue.main.async { completion(token?.token) }
        }
    }
}
