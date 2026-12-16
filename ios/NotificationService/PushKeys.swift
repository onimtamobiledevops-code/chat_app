import CryptoKit
import Foundation
import Security

/// The Signal keys the app leaves for this extension, in the App Group both
/// can read (lib/core/crypto/push_keys.dart): a file encrypted with a key
/// from their shared Keychain group. Gone after logging out.
enum PushKeys {
  static let appGroup = "group.com.ballys.chatApp"
  private static let name = "push-keys"

  static func read() -> [String: Any]? {
    guard
      let folder = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup),
      let file = try? Data(contentsOf: folder.appendingPathComponent("\(name).vault")),
      let key = key()
    else { return nil }
    return open(file, key: key)
  }

  /// AES-256-GCM: 12 bytes of nonce, the ciphertext, 16 bytes of tag.
  static func open(_ file: Data, key: Data) -> [String: Any]? {
    guard let box = try? AES.GCM.SealedBox(combined: file),
      let json = try? AES.GCM.open(box, using: SymmetricKey(data: key))
    else { return nil }
    return try? JSONSerialization.jsonObject(with: json) as? [String: Any]
  }

  /// As flutter_secure_storage keeps it: in base64.
  private static func key() -> Data? {
    let query: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: "flutter_secure_storage_service",
      kSecAttrAccount: "chatwbee.vault.\(name)",
      kSecAttrAccessGroup: appGroup,
      kSecReturnData: true,
      kSecMatchLimit: kSecMatchLimitOne,
    ]
    var found: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
      let data = found as? Data, let base64 = String(data: data, encoding: .utf8)
    else { return nil }
    return Data(base64Encoded: base64)
  }
}
