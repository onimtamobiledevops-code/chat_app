import CommonCrypto
import CryptoKit
import Foundation

/// Opens a Signal envelope for its notification, and changes nothing.
///
/// The app (libsignal_protocol_dart) opens the same envelope again when it
/// fetches the message, and only the app moves the session on. So the two
/// never write the same session, and a message this can't open is still
/// there for the app (MOBILE_INTEGRATION §5.6 "Decrypt each envelope only
/// once"). For several messages in a row this works each one out from the
/// session as the app left it.
struct SignalReader {
  enum Failure: Error {
    case badKeys, badMessage, noSession, alreadyRead, badMac
  }

  private let identity: Proto
  private let preKeys: [String: String]
  private let signedPreKeys: [String: String]
  private let sessions: [String: String]

  /// `keys` is what the app wrote: E2eeStore._savePushKeys.
  init(keys: [String: Any]) throws {
    guard let identity = Self.decode(keys["identity"] as? String) else { throw Failure.badKeys }
    self.identity = try Proto(identity)
    preKeys = keys["preKeys"] as? [String: String] ?? [:]
    signedPreKeys = keys["signedPreKeys"] as? [String: String] ?? [:]
    sessions = keys["sessions"] as? [String: String] ?? [:]
  }

  /// What `sender`'s device `device` wrote. `type` is `prekey` or `whisper`.
  func open(type: String, content: Data, sender: String, device: Int) throws -> Data {
    let states = try sessionStates("\(sender):\(device)")
    switch type {
    case "whisper":
      guard !states.isEmpty else { throw Failure.noSession }
      return try open(try Message(content), in: states)
    case "prekey":
      let bytes = [UInt8](content)
      guard let version = bytes.first, version >> 4 == 3 else { throw Failure.badMessage }
      let first = try Proto(Data(bytes.dropFirst()))
      guard let inner = first.bytes(4), let baseKey = first.bytes(2) else {
        throw Failure.badMessage
      }
      let message = try Message(inner)
      // The app has read one of these before: the session is there.
      if states.contains(where: { $0.baseKey == baseKey }) {
        return try open(message, in: states)
      }
      return try open(message, in: [try newSession(first, baseKey: baseKey)])
    default:
      throw Failure.badMessage
    }
  }

  // MARK: - Sessions

  /// What of a session is needed to read with it.
  private struct State {
    let remoteIdentity: Data
    let localIdentity: Data
    let rootKey: Data
    let ourRatchetKey: Data
    let chains: [Proto]
    let baseKey: Data?
  }

  private func sessionStates(_ address: String) throws -> [State] {
    guard let saved = Self.decode(sessions[address]) else { return [] }
    let record = try Proto(saved)
    return try (record.messages(1) + record.messages(2)).compactMap { session in
      guard let remote = session.bytes(3), let local = session.bytes(2),
        let root = session.bytes(4),
        let ours = try session.messages(6).first?.bytes(2)
      else { return nil }
      return State(
        remoteIdentity: remote, localIdentity: local, rootKey: root, ourRatchetKey: ours,
        chains: try session.messages(7), baseKey: session.bytes(13))
    }
  }

  /// The session a first message starts (X3DH, as the receiver).
  private func newSession(_ first: Proto, baseKey: Data) throws -> State {
    guard let theirIdentity = first.bytes(3), let signedId = first.int(6),
      let signed = Self.decode(signedPreKeys["\(signedId)"]),
      let signedKey = try Proto(signed).bytes(3),
      let ourIdentity = identity.bytes(2), let ourPublicIdentity = identity.bytes(1)
    else { throw Failure.noSession }
    var secret = Data(repeating: 0xFF, count: 32)
    secret += try agree(signedKey, theirIdentity)
    secret += try agree(ourIdentity, baseKey)
    secret += try agree(signedKey, baseKey)
    if let id = first.int(1) {
      guard let oneTime = Self.decode(preKeys["\(id)"]), let key = try Proto(oneTime).bytes(3)
      else { throw Failure.noSession }
      secret += try agree(key, baseKey)
    }
    let derived = derive(secret, salt: Data(count: 32), info: "WhisperText", count: 64)
    return State(
      remoteIdentity: theirIdentity, localIdentity: ourPublicIdentity,
      rootKey: derived.prefix(32), ourRatchetKey: signedKey, chains: [], baseKey: baseKey)
  }

  private func open(_ message: Message, in states: [State]) throws -> Data {
    var failure: Error = Failure.noSession
    for state in states {
      do {
        return try open(message, in: state)
      } catch {
        // An older session may still fit; the first one says it best.
        if case Failure.noSession = failure { failure = error }
      }
    }
    throw failure
  }

  private func open(_ message: Message, in state: State) throws -> Data {
    let keys = try messageKeys(for: message, in: state)
    var mac = HMAC<SHA256>(key: SymmetricKey(data: keys.mac))
    mac.update(data: state.remoteIdentity)
    mac.update(data: state.localIdentity)
    mac.update(data: message.signed)
    guard Data(mac.finalize().prefix(8)) == message.mac else { throw Failure.badMac }
    return try decryptCBC(message.body, key: keys.cipher, iv: keys.iv)
  }

  private struct MessageKeys {
    let cipher: Data
    let mac: Data
    let iv: Data
  }

  /// The furthest ahead a message may be, as in libsignal.
  private static let maxSkipped: UInt64 = 2000

  private func messageKeys(for message: Message, in state: State) throws -> MessageKeys {
    var key: Data
    var index: UInt64
    if let chain = state.chains.last(where: { $0.bytes(1) == message.ratchetKey }) {
      guard let chainKey = try chain.messages(3).first, let bytes = chainKey.bytes(2) else {
        throw Failure.badKeys
      }
      key = bytes
      index = chainKey.int(1) ?? 0
      if index > message.counter {
        // Passed over by the app when it read a later one, or read already.
        guard
          let kept = try chain.messages(4).first(where: { ($0.int(1) ?? 0) == message.counter }),
          let cipher = kept.bytes(2), let mac = kept.bytes(3), let iv = kept.bytes(4)
        else { throw Failure.alreadyRead }
        return MessageKeys(cipher: cipher, mac: mac, iv: iv)
      }
    } else {
      // Their first message since they read one of ours.
      let derived = derive(
        try agree(state.ourRatchetKey, message.ratchetKey), salt: state.rootKey,
        info: "WhisperRatchet", count: 64)
      key = Data(derived.suffix(32))
      index = 0
    }
    guard message.counter - index <= Self.maxSkipped else { throw Failure.badMessage }
    while index < message.counter {
      key = hmac(key, 2)
      index += 1
    }
    let derived = [UInt8](
      derive(hmac(key, 1), salt: Data(count: 32), info: "WhisperMessageKeys", count: 80))
    return MessageKeys(
      cipher: Data(derived[0..<32]), mac: Data(derived[32..<64]), iv: Data(derived[64..<80]))
  }

  // MARK: - Messages

  /// A SignalMessage: a version byte, a protobuf and 8 bytes of MAC.
  private struct Message {
    let ratchetKey: Data
    let counter: UInt64
    let body: Data
    let signed: Data
    let mac: Data

    init(_ data: Data) throws {
      let bytes = [UInt8](data)
      guard bytes.count > 9, bytes[0] >> 4 == 3 else { throw Failure.badMessage }
      signed = Data(bytes.dropLast(8))
      mac = Data(bytes.suffix(8))
      let proto = try Proto(Data(bytes[1..<(bytes.count - 8)]))
      guard let ratchetKey = proto.bytes(1), let counter = proto.int(2), let body = proto.bytes(4)
      else { throw Failure.badMessage }
      self.ratchetKey = ratchetKey
      self.counter = counter
      self.body = body
    }
  }

  // MARK: - Cryptography

  private static func decode(_ base64: String?) -> Data? {
    base64.flatMap { Data(base64Encoded: $0) }
  }

  /// X25519. libsignal's public keys have a type byte (5) in front.
  private func agree(_ privateKey: Data, _ publicKey: Data) throws -> Data {
    guard publicKey.count == 33, publicKey.first == 5 else { throw Failure.badMessage }
    let secret = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey)
      .sharedSecretFromKeyAgreement(
        with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey.dropFirst()))
    return secret.withUnsafeBytes { Data($0) }
  }

  private func derive(_ secret: Data, salt: Data, info: String, count: Int) -> Data {
    HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: secret), salt: salt, info: Data(info.utf8),
      outputByteCount: count
    ).withUnsafeBytes { Data($0) }
  }

  private func hmac(_ key: Data, _ byte: UInt8) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: [byte], using: SymmetricKey(data: key)))
  }

  private func decryptCBC(_ data: Data, key: Data, iv: Data) throws -> Data {
    var out = [UInt8](repeating: 0, count: data.count + kCCBlockSizeAES128)
    var written = 0
    let status = CCCrypt(
      CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
      [UInt8](key), key.count, [UInt8](iv), [UInt8](data), data.count, &out, out.count, &written)
    guard status == kCCSuccess else { throw Failure.badMessage }
    return Data(out.prefix(written))
  }
}

/// A protobuf message's fields by number: enough to read libsignal's.
private struct Proto {
  private var numbers: [Int: UInt64] = [:]
  private var blocks: [Int: [Data]] = [:]

  init(_ data: Data) throws {
    let bytes = [UInt8](data)
    var at = 0

    func varint() throws -> UInt64 {
      var value: UInt64 = 0
      var shift: UInt64 = 0
      while at < bytes.count, shift < 64 {
        let byte = bytes[at]
        at += 1
        value |= UInt64(byte & 0x7F) << shift
        if byte & 0x80 == 0 { return value }
        shift += 7
      }
      throw SignalReader.Failure.badMessage
    }

    func take(_ count: UInt64) throws -> Data {
      guard count <= UInt64(bytes.count - at) else { throw SignalReader.Failure.badMessage }
      defer { at += Int(count) }
      return Data(bytes[at..<(at + Int(count))])
    }

    while at < bytes.count {
      let tag = try varint()
      guard tag >> 3 <= 0xFFFF else { throw SignalReader.Failure.badMessage }
      let field = Int(tag >> 3)
      switch tag & 7 {
      case 0: numbers[field] = try varint()
      case 1: _ = try take(8)
      case 2: blocks[field, default: []].append(try take(try varint()))
      case 5: _ = try take(4)
      default: throw SignalReader.Failure.badMessage
      }
    }
  }

  func int(_ field: Int) -> UInt64? { numbers[field] }

  func bytes(_ field: Int) -> Data? { blocks[field]?.last }

  func messages(_ field: Int) throws -> [Proto] { try (blocks[field] ?? []).map(Proto.init) }
}
