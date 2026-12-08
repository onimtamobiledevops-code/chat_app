import Flutter
import PushKit
import UIKit
import UserNotifications
import flutter_callkit_incoming

@main
@objc class AppDelegate: FlutterAppDelegate, PKPushRegistryDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Message notifications the app shows itself go through the plugins
    // (flutter_local_notifications), with FCM's own (MOBILE_INTEGRATION §12).
    UNUserNotificationCenter.current().delegate = self
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = registrar(forPlugin: "ChatWBeeScreenShare") {
      Self.listenForScreenShare(on: registrar.messenger())
    }

    // Incoming calls ring through CallKit from PushKit (VoIP) pushes, even
    // when the app is closed (MOBILE_INTEGRATION §11–12).
    let voipRegistry = PKPushRegistry(queue: DispatchQueue.main)
    voipRegistry.delegate = self
    voipRegistry.desiredPushTypes = [.voIP]

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Screen sharing on calls: the Broadcast Upload Extension (ios/ScreenShare)
  /// shares the screen, and "stop" asks it to end when the call stops sharing.
  private static func listenForScreenShare(on messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "chatwbee/screen_share", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "stop" else {
          result(FlutterMethodNotImplemented)
          return
        }
        // The extension's SampleHandler listens for this (LiveKit's name).
        CFNotificationCenterPostNotification(
          CFNotificationCenterGetDarwinNotifyCenter(),
          CFNotificationName("iOS_BroadcastRequestStop" as CFString), nil, nil, true)
        result(nil)
      }
  }

  // The app sends this token with PUT /devices/me/voip-token.
  func pushRegistry(
    _ registry: PKPushRegistry,
    didUpdate credentials: PKPushCredentials,
    for type: PKPushType
  ) {
    let token = credentials.token.map { String(format: "%02x", $0) }.joined()
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(token)
  }

  func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP("")
  }

  // iOS ends the app if a VoIP push isn't reported to CallKit straight away.
  func pushRegistry(
    _ registry: PKPushRegistry,
    didReceiveIncomingPushWith payload: PKPushPayload,
    for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    guard type == .voIP else {
      completion()
      return
    }
    let push = payload.dictionaryPayload
    func text(_ key: String) -> String? {
      guard let value = push[key] else { return nil }
      let string = "\(value)".trimmingCharacters(in: .whitespaces)
      return string.isEmpty || string == "<null>" ? nil : string
    }

    let callId = text("callId") ?? UUID().uuidString
    let callerId = text("callerId") ?? ""
    let callerName = text("callerName") ?? callerId
    let isGroup = (push["isGroupCall"] as? Bool) ?? (text("isGroupCall") == "true")
    let isVideo = text("callType") == "video"
    let chatTitle = text("chatTitle")

    let name = isGroup ? "\(callerName) · \(chatTitle ?? "Group")" : callerName
    let handle = isGroup ? (chatTitle ?? callerId) : callerId
    let data = flutter_callkit_incoming.Data(
      id: callId, nameCaller: name, handle: handle, type: isVideo ? 1 : 0)
    data.appName = "ChatWBee"
    data.duration = 50000
    data.handleType = "generic"
    data.supportsVideo = true
    data.maximumCallGroups = 1
    data.maximumCallsPerCallGroup = 1
    data.supportsDTMF = false
    data.supportsHolding = false
    data.supportsGrouping = false
    data.supportsUngrouping = false
    data.includesCallsInRecents = false
    data.audioSessionMode = isVideo ? "videoChat" : "voiceChat"
    data.audioSessionActive = true
    // The same as IncomingCall.toExtra in Dart, to answer from CallKit.
    var extra: [String: Any] = [
      "callId": callId,
      "callType": isVideo ? "video" : "audio",
      "isGroupCall": isGroup,
      "callerId": callerId,
      "callerName": callerName,
    ]
    if let chatId = text("chatId") { extra["chatId"] = chatId }
    if let chatTitle = chatTitle { extra["chatTitle"] = chatTitle }
    if let image = text("callerImageUrl") ?? text("callerProfileImageUrl") {
      extra["callerImageUrl"] = image
    }
    data.extra = extra as NSDictionary

    guard let callKit = SwiftFlutterCallkitIncomingPlugin.sharedInstance else {
      completion()
      return
    }
    callKit.showCallkitIncoming(data, fromPushKit: true) {
      completion()
    }
  }
}
