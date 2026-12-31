import Foundation

/// What a message's notification says, as on Android
/// (ChatWBeeChatRepository.previewOf in the app's Dart code).
enum MessagePreview {
  /// More of a message than a notification can show.
  private static let longest = 1000

  /// `payload` is what was inside the envelope: `{"text": …}` and more.
  static func of(payload: Data, type: String?) -> String? {
    guard let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
      return nil
    }
    let written = String((json["text"] as? String ?? "").prefix(longest))
    let text = plainText(written).trimmingCharacters(in: .whitespacesAndNewlines)
    let label = self.label(type)
    if text.isEmpty { return label }
    guard let type, type != "text", let icon = label.split(separator: " ").first,
      icon.count < label.count
    else { return text }
    return "\(icon) \(text)"
  }

  /// It brings a call's media key (CallKey.isIn in the app's Dart code).
  static func isCallKey(payload: Data) -> Bool {
    let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any]
    if json?["text"] as? String == "🔒 Encrypted call", json?["attachment"] == nil { return true }
    guard let key = json?["callKey"] as? [String: Any] else { return false }
    return key["callId"] is String && key["key"] is String
  }

  /// A view once message, e.g. "📷 View once photo" (ViewOnce.preview in
  /// the app's Dart code).
  static func viewOnce(_ type: String?) -> String {
    switch type {
    case "image": return "📷 View once photo"
    case "video": return "🎥 View once video"
    case "voice": return "🎤 View once voice message"
    case "audio": return "🎵 View once audio"
    default: return "View once message"
    }
  }

  /// For a message that can't be read here, or has no text.
  static func label(_ type: String?) -> String {
    switch type {
    case "image": return "📷 Photo"
    case "video": return "🎥 Video"
    case "audio": return "🎵 Audio"
    case "voice": return "🎤 Voice message"
    case "file": return "📄 File"
    case "location": return "📍 Location"
    case "contact": return "👤 Contact"
    case "sticker": return "Sticker"
    default: return "Message"
    }
  }

  // MARK: - Text formatting

  /// `text` without the markers of its formatting (MOBILE_INTEGRATION §8
  /// "Text formatting"): a notification can't show bold. The same rules as
  /// plainText in lib/core/utils/text_format.dart: change them together.
  static func plainText(_ text: String) -> String {
    let formatted = Formatted(Array(text.utf16))
    return String(decoding: formatted.plain(0, formatted.units.count), as: UTF16.self)
  }

  private struct Formatted {
    static let tick = UInt16(UInt8(ascii: "`"))
    static let markers = Set("*_~`".utf16)
    static let newline = UInt16(UInt8(ascii: "\n"))
    static let addressTail = Set("*_~`.,;:!?)]}".utf16)
    static let address = try? NSRegularExpression(
      pattern: "(?:https?://|www\\.)[^\\s<>\"]+", options: .caseInsensitive)

    let units: [UInt16]
    private let addresses: [Range<Int>]

    init(_ units: [UInt16]) {
      self.units = units
      let text = String(decoding: units, as: UTF16.self) as NSString
      let found =
        Self.address?.matches(
          in: text as String, range: NSRange(location: 0, length: text.length)) ?? []
      addresses = found.map { match in
        // A marker at its very end may close one from before it.
        var end = match.range.location + match.range.length
        while end > match.range.location, Self.addressTail.contains(units[end - 1]) { end -= 1 }
        return match.range.location..<end
      }
    }

    func plain(_ from: Int, _ to: Int) -> [UInt16] {
      var out: [UInt16] = []
      var i = from
      while i < to {
        let unit = units[i]
        if let address = addresses.first(where: { $0.contains(i) }) {
          let end = min(address.upperBound, to)
          out += units[i..<end]
          i = end
        } else if !Self.markers.contains(unit) {
          out.append(unit)
          i += 1
        } else if isFence(i) {
          if let close = fence(after: i + 3), close + 3 <= to {
            out += units[(i + 3)..<close]
            i = close + 3
          } else {
            let end = min(i + 3, to)
            out += units[i..<end]
            i = end
          }
        } else if opens(i), let close = closing(i, to) {
          out += unit == Self.tick ? Array(units[(i + 1)..<close]) : plain(i + 1, close)
          i = close + 1
        } else {
          out.append(unit)
          i += 1
        }
      }
      return out
    }

    private func isFence(_ i: Int) -> Bool {
      i + 2 < units.count && units[i...(i + 2)].allSatisfy { $0 == Self.tick }
    }

    /// The end of a block that has something in it.
    private func fence(after start: Int) -> Int? {
      guard start < units.count, !isFence(start) else { return nil }
      return (start..<units.count).first(where: isFence)
    }

    private func opens(_ i: Int) -> Bool {
      (i == 0 || !isWord(units[i - 1])) && i + 1 < units.count && !isSpace(units[i + 1])
    }

    private func closes(_ i: Int) -> Bool {
      !isSpace(units[i - 1]) && (i + 1 == units.count || !isWord(units[i + 1]))
        && !addresses.contains { $0.contains(i) }
    }

    private func closing(_ open: Int, _ to: Int) -> Int? {
      var i = open + 1
      while i < to, units[i] != Self.newline {
        if i > open + 1, units[i] == units[open], closes(i) { return i }
        i += 1
      }
      return nil
    }

    private func isWord(_ unit: UInt16) -> Bool {
      guard let scalar = Unicode.Scalar(unit) else { return false }
      switch scalar.properties.generalCategory {
      case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
        .decimalNumber, .letterNumber, .otherNumber,
        .nonspacingMark, .spacingMark, .enclosingMark:
        return true
      default:
        return false
      }
    }

    private func isSpace(_ unit: UInt16) -> Bool {
      switch unit {
      case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F,
        0x3000, 0xFEFF:
        return true
      default:
        return false
      }
    }
  }
}
