import UserNotifications

/// Message pushes reach iOS as an alert that only says "New message"
/// (MOBILE_INTEGRATION §12): the text is end-to-end encrypted for the
/// app's Signal sessions, which live in the app's Dart code and can't be
/// opened here. This shows who the message is from and what it is, e.g.
/// "Nimal" and "📷 Photo", and keeps each chat's notifications together.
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
      content.title = sender
      content.body = action == "mention" ? "Mentioned you" : Self.label(push["messageType"])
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

  private static func label(_ type: String?) -> String {
    switch type {
    case "image": return "📷 Photo"
    case "video": return "🎥 Video"
    case "audio": return "🎵 Audio"
    case "voice": return "🎤 Voice message"
    case "file": return "📄 File"
    case "location": return "📍 Location"
    case "contact": return "👤 Contact"
    case "sticker": return "Sticker"
    default: return "New message"
    }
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
