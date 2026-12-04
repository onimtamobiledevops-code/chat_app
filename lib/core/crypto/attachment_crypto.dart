import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// A file encrypted for upload, and what a receiver needs to open it. The
/// [key] and [digest] travel inside the end-to-end encrypted message, never
/// to the server on their own.
class EncryptedAttachment {
  /// What to upload: `iv ‖ ciphertext ‖ mac`.
  final Uint8List blob;

  /// 64 bytes: the AES-256 key, then the HMAC-SHA256 key.
  final Uint8List key;

  /// SHA-256 of [blob].
  final Uint8List digest;

  const EncryptedAttachment(this.blob, this.key, this.digest);
}

/// The downloaded file isn't the one the sender encrypted.
class AttachmentCryptoException implements Exception {
  final String message;

  const AttachmentCryptoException(this.message);

  @override
  String toString() => message;
}

/// Attachments as Signal encrypts them (MOBILE_INTEGRATION §9):
///
/// - `blob = iv (16) ‖ AES-256-CBC-PKCS7(aesKey, iv, file) ‖
///   HMAC-SHA256(macKey, iv ‖ ciphertext)`
/// - `digest = SHA-256(blob)`
///
/// The work runs on another isolate: files can be 25 MB.
abstract final class AttachmentCrypto {
  static const keyLength = 64;
  static const _ivLength = 16;
  static const _macLength = 32;

  static Future<EncryptedAttachment> encrypt(Uint8List file) =>
      Isolate.run(() => _encrypt(file));

  /// Checks [digest] and the MAC before decrypting.
  static Future<Uint8List> decrypt(
    Uint8List blob, {
    required Uint8List key,
    required Uint8List digest,
  }) => Isolate.run(() => _decrypt(blob, key, digest));

  static final _aes = AesCbc.with256bits(macAlgorithm: MacAlgorithm.empty);
  static final _hmac = Hmac.sha256();
  static final _sha256 = Sha256();

  static Future<EncryptedAttachment> _encrypt(Uint8List file) async {
    final random = Random.secure();
    Uint8List randomBytes(int length) =>
        Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
    final key = randomBytes(keyLength);
    final iv = randomBytes(_ivLength);

    final box = await _aes.encrypt(
      file,
      secretKey: SecretKey(key.sublist(0, 32)),
      nonce: iv,
    );
    final signed = Uint8List(_ivLength + box.cipherText.length)
      ..setAll(0, iv)
      ..setAll(_ivLength, box.cipherText);
    final mac = await _hmac.calculateMac(
      signed,
      secretKey: SecretKey(key.sublist(32)),
    );
    final blob = Uint8List(signed.length + _macLength)
      ..setAll(0, signed)
      ..setAll(signed.length, mac.bytes);
    final digest = await _sha256.hash(blob);
    return EncryptedAttachment(blob, key, Uint8List.fromList(digest.bytes));
  }

  static Future<Uint8List> _decrypt(
    Uint8List blob,
    Uint8List key,
    Uint8List digest,
  ) async {
    if (key.length != keyLength) {
      throw const AttachmentCryptoException('The attachment key is invalid.');
    }
    if (blob.length < _ivLength + 16 + _macLength) {
      throw const AttachmentCryptoException('The attachment is incomplete.');
    }
    final hash = await _sha256.hash(blob);
    if (!_equal(hash.bytes, digest)) {
      throw const AttachmentCryptoException(
        "The attachment doesn't match what was sent.",
      );
    }
    final signedLength = blob.length - _macLength;
    final mac = await _hmac.calculateMac(
      Uint8List.sublistView(blob, 0, signedLength),
      secretKey: SecretKey(key.sublist(32)),
    );
    if (!_equal(mac.bytes, Uint8List.sublistView(blob, signedLength))) {
      throw const AttachmentCryptoException(
        "The attachment doesn't match what was sent.",
      );
    }
    final plain = await _aes.decrypt(
      SecretBox(
        Uint8List.sublistView(blob, _ivLength, signedLength),
        nonce: Uint8List.sublistView(blob, 0, _ivLength),
        mac: Mac.empty,
      ),
      secretKey: SecretKey(key.sublist(0, 32)),
    );
    return Uint8List.fromList(plain);
  }

  /// Constant time, so a forged MAC can't be found byte by byte.
  static bool _equal(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }
}
