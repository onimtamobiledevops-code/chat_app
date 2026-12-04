import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

/// The building blocks of ChatWBee's message history and recovery
/// (MOBILE_INTEGRATION §5.9): sealed boxes, keys derived from the recovery
/// code, the keyring, and the history copy of a message.
///
/// Checked byte for byte against the guide's test vectors in the tests.

final _x25519 = X25519();
final _aesGcm = AesGcm.with256bits();
final _random = Random.secure();

Uint8List randomBytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

/// HKDF-SHA256.
Future<Uint8List> hkdfSha256({
  required List<int> ikm,
  required List<int> salt,
  required String info,
  int length = 32,
}) async {
  final key = await Hkdf(
    hmac: Hmac.sha256(),
    outputLength: length,
  ).deriveKey(secretKey: SecretKey(ikm), nonce: salt, info: utf8.encode(info));
  return Uint8List.fromList(await key.extractBytes());
}

/// An X25519 key pair as raw 32-byte keys.
class X25519Keys {
  final Uint8List privateKey;
  final Uint8List publicKey;

  const X25519Keys(this.privateKey, this.publicKey);

  static Future<X25519Keys> generate() => fromPrivateKey(randomBytes(32));

  static Future<X25519Keys> fromPrivateKey(List<int> privateKey) async {
    final pair = await _x25519.newKeyPairFromSeed(privateKey);
    final publicKey = await pair.extractPublicKey();
    return X25519Keys(
      Uint8List.fromList(privateKey),
      Uint8List.fromList(publicKey.bytes),
    );
  }
}

Future<Uint8List> _sharedSecret(
  List<int> privateKey,
  List<int> publicKey,
) async {
  final secret = await _x25519.sharedSecretKey(
    keyPair: await _x25519.newKeyPairFromSeed(privateKey),
    remotePublicKey: SimplePublicKey(publicKey, type: KeyPairType.x25519),
  );
  return Uint8List.fromList(await secret.extractBytes());
}

/// AES-256-GCM. Returns the ciphertext followed by its 16-byte tag.
Future<Uint8List> _aesGcmEncrypt({
  required List<int> key,
  required List<int> nonce,
  required List<int> plaintext,
  required List<int> aad,
}) async {
  final box = await _aesGcm.encrypt(
    plaintext,
    secretKey: SecretKey(key),
    nonce: nonce,
    aad: aad,
  );
  return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
}

Future<Uint8List> _aesGcmDecrypt({
  required List<int> key,
  required List<int> nonce,
  required List<int> ciphertextAndTag,
  required List<int> aad,
}) async {
  if (ciphertextAndTag.length < 16) {
    throw const FormatException('Ciphertext too short');
  }
  final split = ciphertextAndTag.length - 16;
  final plaintext = await _aesGcm.decrypt(
    SecretBox(
      ciphertextAndTag.sublist(0, split),
      nonce: nonce,
      mac: Mac(ciphertextAndTag.sublist(split)),
    ),
    secretKey: SecretKey(key),
    aad: aad,
  );
  return Uint8List.fromList(plaintext);
}

// ─────────────────────────── Sealed box v1 ───────────────────────────

/// Seals [plaintext] to an X25519 [recipientPublicKey]:
/// `0x01 ‖ E.public ‖ nonce ‖ AES-256-GCM(key, nonce, plaintext, aad = context)`
/// with `key = HKDF-SHA256(X25519(E, R), salt = E.public ‖ R, info = context)`.
Future<Uint8List> sealBox({
  required List<int> plaintext,
  required List<int> recipientPublicKey,
  required String context,
  @visibleForTesting List<int>? ephemeralPrivateKey,
  @visibleForTesting List<int>? nonce,
}) async {
  final ephemeral = await X25519Keys.fromPrivateKey(
    ephemeralPrivateKey ?? randomBytes(32),
  );
  final shared = await _sharedSecret(ephemeral.privateKey, recipientPublicKey);
  final key = await hkdfSha256(
    ikm: shared,
    salt: [...ephemeral.publicKey, ...recipientPublicKey],
    info: context,
  );
  final iv = nonce ?? randomBytes(12);
  final sealed = await _aesGcmEncrypt(
    key: key,
    nonce: iv,
    plaintext: plaintext,
    aad: utf8.encode(context),
  );
  return Uint8List.fromList([1, ...ephemeral.publicKey, ...iv, ...sealed]);
}

/// Opens a [sealBox] box with the recipient's X25519 [privateKey]. Throws
/// if it wasn't sealed to that key with the same [context].
Future<Uint8List> openBox({
  required List<int> box,
  required List<int> privateKey,
  required String context,
}) async {
  if (box.length < 1 + 32 + 12 + 16 || box[0] != 1) {
    throw const FormatException('Not a sealed box v1');
  }
  final ephemeralPublic = box.sublist(1, 33);
  final nonce = box.sublist(33, 45);
  final recipient = await X25519Keys.fromPrivateKey(privateKey);
  final shared = await _sharedSecret(privateKey, ephemeralPublic);
  final key = await hkdfSha256(
    ikm: shared,
    salt: [...ephemeralPublic, ...recipient.publicKey],
    info: context,
  );
  return _aesGcmDecrypt(
    key: key,
    nonce: nonce,
    ciphertextAndTag: box.sublist(45),
    aad: utf8.encode(context),
  );
}

/// The contexts sealed boxes are bound to. `userId` is always the keyring
/// owner's number.
abstract final class SealContext {
  static String messageKey(String messageId, String userId, int keyVersion) =>
      'ChatWBee message key v1|$messageId|$userId|$keyVersion';

  static String keyring(String userId, int signalDeviceId) =>
      'ChatWBee keyring v1|$userId|$signalDeviceId';

  static String backup(String userId) => 'ChatWBee backup v1|$userId';
}

// ─────────────────────────── Recovery code ───────────────────────────

/// The 30-character code the user writes down. It is never stored on the
/// phone or sent to the server: only keys derived from it are used.
abstract final class RecoveryCode {
  static const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const length = 30;

  /// A new random code, normalized (no dashes).
  static String generate() => String.fromCharCodes(
    List.generate(
      length,
      // 32 letters, so 5 random bits each: no bias.
      (_) => alphabet.codeUnitAt(_random.nextInt(alphabet.length)),
    ),
  );

  /// `K7QF9-M2XHV-…`: 6 groups of 5.
  static String format(String code) => [
    for (var i = 0; i < code.length; i += 5)
      code.substring(i, min(i + 5, code.length)),
  ].join('-');

  /// What the user typed as a normalized code, or `null` if it can't be
  /// one: uppercase, no spaces or dashes, O read as 0 and I or L as 1.
  static String? normalize(String typed) {
    final code = normalizeGroup(typed);
    if (code.length != length) return null;
    for (final char in code.split('')) {
      if (!alphabet.contains(char)) return null;
    }
    return code;
  }

  /// Part of a code as typed, read the same forgiving way as [normalize].
  static String normalizeGroup(String typed) => typed
      .toUpperCase()
      .replaceAll(RegExp(r'[\s-]'), '')
      .replaceAll('O', '0')
      .replaceAll(RegExp('[IL]'), '1');

  /// The backup key pair and the `authKey` the server checks. [code] must
  /// be normalized.
  static Future<RecoveryKeys> derive(String code, String userId) async {
    final ikm = utf8.encode(code);
    final salt = utf8.encode('ChatWBee recovery v1');
    final seed = await hkdfSha256(
      ikm: ikm,
      salt: salt,
      info: 'backup key|$userId',
    );
    final authKey = await hkdfSha256(
      ikm: ikm,
      salt: salt,
      info: 'auth key|$userId',
    );
    return RecoveryKeys(
      backup: await X25519Keys.fromPrivateKey(seed),
      authKey: authKey,
    );
  }
}

class RecoveryKeys {
  /// The keyring is sealed to [backup]'s public key.
  final X25519Keys backup;

  /// Proves the code to the server, which keeps only a salted hash.
  final Uint8List authKey;

  const RecoveryKeys({required this.backup, required this.authKey});
}

// ─────────────────────────── Keyring ───────────────────────────

/// All of a user's history private keys, every version, so old messages
/// stay readable.
class Keyring {
  final String userId;
  final Map<int, Uint8List> keys;

  const Keyring(this.userId, this.keys);

  int? get latestVersion => keys.isEmpty ? null : keys.keys.reduce(max);

  Uint8List encode() => utf8.encode(
    jsonEncode({
      'v': 1,
      'userId': userId,
      'keys': [
        for (final entry
            in (keys.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
          {'keyVersion': entry.key, 'privateKey': base64Encode(entry.value)},
      ],
    }),
  );

  static Keyring decode(List<int> bytes) {
    final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    if (json['v'] != 1) throw const FormatException('Unknown keyring version');
    return Keyring(json['userId'] as String, {
      for (final key in json['keys'] as List)
        (key['keyVersion'] as num).toInt(): base64Decode(
          key['privateKey'] as String,
        ),
    });
  }
}

/// What the primary signs (XEdDSA, with its Signal identity key) when it
/// creates history key [keyVersion].
Uint8List historyKeySignatureMessage(
  String userId,
  int keyVersion,
  List<int> publicKey,
) => Uint8List.fromList([
  ...utf8.encode('ChatWBee history key v1|$userId|$keyVersion|'),
  ...publicKey,
]);

// ─────────────────────────── History copy ───────────────────────────

/// A member's current history key, from `GET /chats/{chatId}/devices`.
class HistoryKey {
  final String userId;
  final int keyVersion;
  final Uint8List publicKey;
  final Uint8List signature;
  final int signerSignalDeviceId;

  const HistoryKey({
    required this.userId,
    required this.keyVersion,
    required this.publicKey,
    required this.signature,
    required this.signerSignalDeviceId,
  });

  factory HistoryKey.fromJson(Map<String, dynamic> json) => HistoryKey(
    userId: json['userId'] as String,
    keyVersion: (json['keyVersion'] as num).toInt(),
    publicKey: base64Decode(json['publicKey'] as String),
    signature: base64Decode(json['signature'] as String),
    signerSignalDeviceId: (json['signerSignalDeviceId'] as num).toInt(),
  );
}

String _messageAad(String chatId, String messageId) =>
    'ChatWBee message v1|$chatId|$messageId';

/// Encrypts [payload] once with a random message key and seals that key to
/// each of [keys]. Returns the `history` object of a send request.
Future<Map<String, dynamic>> encryptHistoryCopy({
  required String chatId,
  required String messageId,
  required List<int> payload,
  required List<HistoryKey> keys,
  @visibleForTesting List<int>? messageKey,
  @visibleForTesting List<int>? nonce,
  @visibleForTesting List<int>? ephemeralPrivateKey,
}) async {
  final key = messageKey ?? randomBytes(32);
  final iv = nonce ?? randomBytes(12);
  final sealed = await _aesGcmEncrypt(
    key: key,
    nonce: iv,
    plaintext: payload,
    aad: utf8.encode(_messageAad(chatId, messageId)),
  );
  return {
    'ciphertext': base64Encode([1, ...iv, ...sealed]),
    'keys': [
      for (final member in keys)
        {
          'userId': member.userId,
          'keyVersion': member.keyVersion,
          'wrappedKey': base64Encode(
            await sealBox(
              plaintext: key,
              recipientPublicKey: member.publicKey,
              context: SealContext.messageKey(
                messageId,
                member.userId,
                member.keyVersion,
              ),
              ephemeralPrivateKey: ephemeralPrivateKey,
              nonce: nonce,
            ),
          ),
        },
    ],
  };
}

/// Opens a message's history copy with the private key for its
/// `keyVersion`. Throws if any step fails.
Future<Uint8List> decryptHistoryCopy({
  required String chatId,
  required String messageId,
  required String userId,
  required int keyVersion,
  required List<int> historyPrivateKey,
  required List<int> wrappedKey,
  required List<int> ciphertext,
}) async {
  final messageKey = await openBox(
    box: wrappedKey,
    privateKey: historyPrivateKey,
    context: SealContext.messageKey(messageId, userId, keyVersion),
  );
  if (ciphertext.length < 13 || ciphertext[0] != 1) {
    throw const FormatException('Unknown history copy version');
  }
  return _aesGcmDecrypt(
    key: messageKey,
    nonce: ciphertext.sublist(1, 13),
    ciphertextAndTag: ciphertext.sublist(13),
    aad: utf8.encode(_messageAad(chatId, messageId)),
  );
}
