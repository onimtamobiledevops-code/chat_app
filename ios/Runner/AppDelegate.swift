import AVFoundation
import CallKit
import Flutter
import PushKit
import UIKit
import UserNotifications
import flutter_callkit_incoming
import livekit_client

@main
@objc class AppDelegate: FlutterAppDelegate, PKPushRegistryDelegate,
  CallkitIncomingAppDelegate, CXCallObserverDelegate
{
  /// Over the app while it's away, so the app switcher shows the logo
  /// instead of the chats (as WhatsApp does).
  private var cover: UIView?

  /// The observer of screen recording, for view once messages.
  private var screenCapture: NSObjectProtocol?

  /// A password field, with the app's window in its secure layer: while
  /// it's secure, screenshots and recordings show the app black, as
  /// Android's secure window does (for view once messages).
  private var screenGuard: UITextField?

  /// Every call on the phone, normal ones too: when the one that put an app
  /// call on hold is over, the app call comes back.
  private let calls = CXCallObserver()

  /// CallKit took the call's audio for another call (a hold), so the audio
  /// engine starts again when it's back.
  private var audioTaken = false

  /// Says to Dart that another app shared something (SharedInbox).
  private var sharedIn: FlutterMethodChannel?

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
    if let registrar = registrar(forPlugin: "ChatWBeeDeliveredNotifications") {
      Self.listenForDeliveredNotifications(on: registrar.messenger())
    }
    if let registrar = registrar(forPlugin: "ChatWBeeSharedIn") {
      sharedIn = SharedInbox.listen(on: registrar.messenger())
    }

    // Incoming calls ring through CallKit from PushKit (VoIP) pushes, even
    // when the app is closed (MOBILE_INTEGRATION §11–12).
    let voipRegistry = PKPushRegistry(queue: DispatchQueue.main)
    voipRegistry.delegate = self
    voipRegistry.desiredPushTypes = [.voIP]
    calls.setDelegate(self, queue: DispatchQueue.main)

    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(coverApp),
      name: UIApplication.willResignActiveNotification, object: nil)
    center.addObserver(
      self, selector: #selector(uncoverApp),
      name: UIApplication.didBecomeActiveNotification, object: nil)

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// The share extension opened the app with what another app shared. Dart
  /// also asks when it starts, as it isn't listening yet on a cold start.
  override func application(
    _ app: UIApplication, open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if url.scheme == SharedInbox.scheme {
      sharedIn?.invokeMethod("pending", arguments: nil)
      return true
    }
    return super.application(app, open: url, options: options)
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
  /// mirrored or shared, so an open view once message can hide; and keeps
  /// it out of screenshots meanwhile (MOBILE_INTEGRATION §8 "View once").
  private func listenForScreenCapture(on messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "chatwbee/screen_security", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "isCaptured": result(UIScreen.main.isCaptured)
      case "secure":
        self?.secureScreen(call.arguments as? Bool == true)
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    screenCapture = NotificationCenter.default.addObserver(
      forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main
    ) { _ in
      channel.invokeMethod("capturedChanged", arguments: UIScreen.main.isCaptured)
    }
  }

  /// Screenshots show the app black (on) or as it is (off).
  private func secureScreen(_ on: Bool) {
    if on, screenGuard == nil { setUpScreenGuard() }
    screenGuard?.isSecureTextEntry = on
  }

  /// Once, when a view once message first opens: the window's layer goes
  /// into the secure layer of a password field, the one iOS leaves out of
  /// screenshots and recordings (as the screen_protector package does).
  /// While the field isn't secure, nothing is left out.
  private func setUpScreenGuard() {
    guard let window = window, let root = window.layer.superlayer else { return }
    let field = UITextField(frame: .zero)
    field.isUserInteractionEnabled = false
    field.isAccessibilityElement = false
    window.addSubview(field)
    // The secure one: the last since iOS 17, the first before.
    let layers = field.layer.sublayers
    let secure: CALayer?
    if #available(iOS 17.0, *) {
      secure = layers?.last
    } else {
      secure = layers?.first
    }
    guard let secure else {
      field.removeFromSuperview()
      return
    }
    root.addSublayer(field.layer)
    secure.addSublayer(window.layer)
    screenGuard = field
  }

  /// The notifications iOS showed itself for pushes while the app was away
  /// (NotificationService opened the messages), which the app's own
  /// plugin can't see: so they go when their chat is opened, or their
  /// message disappears (MOBILE_INTEGRATION §7 "Disappearing messages").
  private static func listenForDeliveredNotifications(on messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "chatwbee/delivered_notifications", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        let center = UNUserNotificationCenter.current()
        switch call.method {
        case "list":
          center.getDeliveredNotifications { delivered in
            let pushes = delivered.compactMap(Self.describe)
            DispatchQueue.main.async { result(pushes) }
          }
        case "remove":
          center.removeDeliveredNotifications(withIdentifiers: call.arguments as? [String] ?? [])
          result(nil)
        default: result(FlutterMethodNotImplemented)
        }
      }
  }

  /// A push's notification, as the app needs it: `nil` for the app's own,
  /// which aren't pushes. A push's fields are in `Details`, a JSON string,
  /// and some at the top level too (MOBILE_INTEGRATION §12).
  private static func describe(_ notification: UNNotification) -> [String: Any]? {
    let request = notification.request
    let info = request.content.userInfo
    var details: [String: Any] = [:]
    if let json = info["Details"] as? String, let data = json.data(using: .utf8),
      let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
      details = parsed
    }
    func field(_ key: String) -> String? {
      guard let value = details[key] ?? info[key] else { return nil }
      let text = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
      return text.isEmpty || text == "<null>" ? nil : text
    }
    func orNull(_ value: String?) -> Any {
      if let value { return value }
      return NSNull()
    }
    guard let action = field("action") else { return nil }
    let sent = field("timestamp").flatMap { Double($0) }
    let thread = request.content.threadIdentifier
    return [
      "id": request.identifier,
      "action": action,
      "chatId": orNull(field("chatId") ?? (thread.isEmpty ? nil : thread)),
      "messageId": orNull(field("messageId")),
      // Milliseconds, as the push's `timestamp`.
      "sentAt": sent ?? notification.date.timeIntervalSince1970 * 1000,
      "expiresAt": orNull(field("expiresAt")),
    ]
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
    // "Hold & Accept" for a normal call that comes during this one, as in
    // CallKitAlerts' own params.
    data.supportsHolding = true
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

  // MARK: - CallKit, through flutter_callkit_incoming

  // Answered, declined or ended at once, as the plugin does with no app
  // delegate: the app does the rest from the plugin's events.
  func onAccept(_ call: Call, _ action: CXAnswerCallAction) {
    action.fulfill()
  }

  func onDecline(_ call: Call, _ action: CXEndCallAction) {
    audioTaken = false
    action.fulfill()
  }

  func onEnd(_ call: Call, _ action: CXEndCallAction) {
    audioTaken = false
    action.fulfill()
  }

  func onTimeOut(_ call: Call) {}

  func providerDidReset() {
    audioTaken = false
  }

  /// CallKit took the audio: for another call if this one goes on (it's on
  /// hold), or because it's over.
  func didDeactivateAudioSession(_ audioSession: AVAudioSession) {
    audioTaken = calls.calls.contains { !$0.hasEnded }
  }

  /// CallKit gave the audio back. After a hold, WebRTC's audio engine can
  /// stay silent, still set up for the audio it had, so it's made again:
  /// LiveKit's way, unavailable and then available.
  func didActivateAudioSession(_ audioSession: AVAudioSession) {
    guard audioTaken else { return }
    audioTaken = false
    LiveKitPlugin.setEngineAvailability(isInputAvailable: false, isOutputAvailable: false)
    LiveKitPlugin.setEngineAvailability(isInputAvailable: true, isOutputAvailable: true)
  }

  // MARK: - The phone's other calls

  /// As on WhatsApp: when the normal call is over, the app call it put on
  /// hold comes back. When iOS resumes it itself, this does nothing.
  func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
    guard call.hasEnded else { return }
    // A moment for iOS first.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
      self?.resumeHeldCalls()
    }
  }

  private func resumeHeldCalls() {
    let live = calls.calls.filter { !$0.hasEnded }
    // Another call still has the phone.
    guard !live.isEmpty, live.allSatisfy({ $0.isOnHold }) else { return }
    for call in live {
      // The plugin takes only the app's own calls off hold.
      SwiftFlutterCallkitIncomingPlugin.sharedInstance?.holdCall(
        call.uuid.uuidString, onHold: false)
    }
  }
}
