import Flutter
import UIKit
import Security

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    PushHub.shared.configure()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    PushHub.shared.registered(apnsToken: deviceToken)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DobraWorkspace") {
      registrar.register(WorkspaceFactory(messenger: registrar.messenger()), withId: "ru.tyotya.ios/workspace")
      let appCheck = FlutterMethodChannel(name: "ru.tyotya/native-app-check", binaryMessenger: registrar.messenger())
      appCheck.setMethodCallHandler { call, result in
        guard call.method == "token" else { result(FlutterMethodNotImplemented); return }
        GatewayAppCheck.token { token in
          if let token = token { result(token) }
          else { result(FlutterError(code:"APP_CHECK",message:"Не удалось подтвердить приложение",details:nil)) }
        }
      }
      let vault = FlutterMethodChannel(name: "ru.tyotya/child-vault", binaryMessenger: registrar.messenger())
      vault.setMethodCallHandler { call, result in
        let query: [String: Any] = [kSecClass as String:kSecClassGenericPassword,
          kSecAttrService as String:"ru.tyotya.child-v1",kSecAttrAccount as String:"session"]
        switch call.method {
        case "read":
          var q=query; q[kSecReturnData as String]=true; q[kSecMatchLimit as String]=kSecMatchLimitOne
          var data: CFTypeRef?; let status=SecItemCopyMatching(q as CFDictionary,&data)
          if status == errSecItemNotFound { result(nil) }
          else if status == errSecSuccess, let bytes=data as? Data { result(String(data:bytes,encoding:.utf8)) }
          else { result(FlutterError(code:"CHILD_VAULT",message:"Не удалось прочитать подключение",details:nil)) }
        case "write":
          guard let token=call.arguments as? String, token.range(of:"^[a-f0-9]{64}$",options:.regularExpression) != nil else {
            result(FlutterError(code:"CHILD_VAULT",message:"Неверный ключ",details:nil));return
          }
          let attrs:[String:Any]=[kSecValueData as String:Data(token.utf8),kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
          var status=SecItemUpdate(query as CFDictionary,attrs as CFDictionary)
          if status == errSecItemNotFound { status=SecItemAdd(query.merging(attrs){_,new in new} as CFDictionary,nil) }
          if status == errSecSuccess { result(nil) } else { result(FlutterError(code:"CHILD_VAULT",message:"Не удалось сохранить подключение",details:nil)) }
        case "delete":
          let status=SecItemDelete(query as CFDictionary)
          if status == errSecSuccess || status == errSecItemNotFound { result(nil) } else { result(FlutterError(code:"CHILD_VAULT",message:"Не удалось удалить подключение",details:nil)) }
        default:result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}
