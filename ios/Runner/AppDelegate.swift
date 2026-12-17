import Flutter
import PushKit
import UIKit
import UserNotifications
import flutter_callkit_incoming

@main
@objc class AppDelegate: FlutterAppDelegate, PKPushRegistryDelegate {
  /// Over the app while it's away, so the app switcher shows the logo
  /// instead of the chats (as WhatsApp does).
  private var cover: UIView?

  /// The observer of screen recording, for view once messages.
  private var screenCapture: NSObjectProtocol?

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
    if let registrar = registrar(forPlugin: "ChatWBeeScreenSecurity") {
      listenForScreenCapture(on: registrar.messenger())
    }

    // Incoming calls ring through CallKit from PushKit (VoIP) pushes, even
    // when the app is closed (MOBILE_INTEGRATION §11–12).
    let voipRegistry = PKPushRegistry(queue: DispatchQueue.main)
    voipRegistry.delegate = self
    voipRegistry.desiredPushTypes = [.voIP]

    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(coverApp),
      name: UIApplication.willResignActiveNotification, object: nil)
    center.addObserver(
      self, selector: #selector(uncoverApp),
      name: UIApplication.didBecomeActiveNotification, object: nil)

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// iOS keeps a picture of the app for the app switcher when it goes
  /// away, so the logo goes over it first: also while Control Center or a
  /// system alert is over the app.
  @objc private func coverApp() {
    guard cover == nil, let window = window else { return }
    let cover = UIView(frame: window.bounds)
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    // The chat list's own background (AppThemePalette.green).
    cover.backgroundColor = UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0x0D / 255.0, green: 0x17 / 255.0, blue: 0x11 / 255.0, alpha: 1)
        : UIColor(red: 0xF3 / 255.0, green: 0xFA / 255.0, blue: 0xF4 / 255.0, alpha: 1)
    }
    if let image = UIImage(named: "PrivacyLogo") {
      let logo = UIImageView(image: image)
      logo.frame = CGRect(x: 0, y: 0, width: 96, height: 96)
      logo.center = CGPoint(x: cover.bounds.midX, y: cover.bounds.midY)
      logo.autoresizingMask = [
        .flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin,
      ]
      logo.layer.cornerRadius = 22
      logo.layer.cornerCurve = .continuous
      logo.clipsToBounds = true
      cover.addSubview(logo)
    }
    // Above anything shown over the app too, e.g. a photo picker.
    window.addSubview(cover)
    self.cover = cover
  }

  @objc private func uncoverApp() {
    cover?.removeFromSuperview()
    cover = nil
  }

  /// Tells the app when the screen starts or stops being recorded,
  /// mirrored or shared, so an open view once message can hide
  /// (MOBILE_INTEGRATION §8 "View once"). Screenshots can't be stopped.
  private func listenForScreenCapture(on messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "chatwbee/screen_security", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isCaptured": result(UIScreen.main.isCaptured)
      // Android's secure window: iOS has none.
      case "secure": result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    screenCapture = NotificationCenter.default.addObserver(
      forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main
    ) { _ in
      channel.invokeMethod("capturedChanged", arguments: UIScreen.main.isCaptured)
    }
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
    // A group call's push has the caller's own picture even for members the
    // caller blocked (MOBILE_INTEGRATION §6 "Blocking"): only the group's.
    if let image = isGroup
      ? text("callerImageUrl")
      : text("callerImageUrl") ?? text("callerProfileImageUrl")
    {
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
