import UserNotifications

/// Message pushes reach iOS as an alert that only says "New message"
/// (MOBILE_INTEGRATION §12), with the message itself end-to-end encrypted.
/// This opens it with the keys the app left (PushKeys) and shows who wrote
/// what. One it can't open, e.g. too long for a push, says what it is:
/// "📷 Photo". Nothing is fetched: the server takes no requests from a
/// locked app. Keeps each chat's notifications together, too.
class NotificationService: UNNotificationServiceExtension {
  private var contentHandler: ((UNNotificationContent) -> Void)?
  private var content: UNMutableNotificationContent?

  override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
      contentHandler(request.content)
      return
    }
    self.contentHandler = contentHandler
    self.content = content

    let push = Push(request.content.userInfo)
    if let action = push["action"], action == "new_message" || action == "mention",
      let sender = push["senderName"] ?? push["senderId"]
    {
      let message = Self.message(in: push)
      content.title = sender
      content.body =
        push["viewOnce"] == "true"
        // No content comes with it (MOBILE_INTEGRATION §8 "View once").
        ? MessagePreview.viewOnce(push["messageType"])
        : message.flatMap { MessagePreview.of(payload: $0, type: push["messageType"]) }
          ?? (action == "mention" ? "Mentioned you" : Self.label(push["messageType"]))
      if let message, MessagePreview.isCallKey(payload: message) {
        // For the app, not the user: the call itself rings. An extension
        // can't drop an alert, so it only goes on the list, silently.
        content.sound = nil
        content.interruptionLevel = .passive
      }
    }
    // Alerts from ChatWBee come with their own title and text.
    if let chatId = push["chatId"] {
      content.threadIdentifier = chatId
    }
    contentHandler(content)
  }

  /// Out of time: the alert as it came.
  override func serviceExtensionTimeWillExpire() {
    if let contentHandler, let content {
      contentHandler(content)
    }
  }

  /// What was inside the message's envelope, if this phone can open it.
  private static func message(in push: Push) -> Data? {
    guard let type = push["envelopeType"],
      let content = push["envelope"].flatMap({ Data(base64Encoded: $0) }),
      let sender = push["senderId"],
      let device = push["senderSignalDeviceId"].flatMap(Int.init),
      let keys = PushKeys.read()
    else { return nil }
    return try? SignalReader(keys: keys)
      .open(type: type, content: content, sender: sender, device: device)
  }

  private static func label(_ type: String?) -> String {
    let label = MessagePreview.label(type)
    return label == "Message" ? "New message" : label
  }
}

/// A push's fields: `Details` is a JSON string holding most of them, and
/// some are copied to the top level too.
private struct Push {
  private let details: [String: Any]
  private let info: [AnyHashable: Any]

  init(_ info: [AnyHashable: Any]) {
    self.info = info
    if let json = info["Details"] as? String,
      let data = json.data(using: .utf8),
      let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
      details = parsed
    } else {
      details = [:]
    }
  }

  subscript(key: String) -> String? {
    guard let value = details[key] ?? info[key] else { return nil }
    let text = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty || text == "<null>" ? nil : text
  }
}
