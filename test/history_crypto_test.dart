import 'dart:convert';
import 'dart:typed_data';

import 'package:chat_app/core/crypto/history_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// The test vectors from MOBILE_INTEGRATION §5.9: each must match byte for
/// byte, or other ChatWBee apps can't read what this one writes.
void main() {
  const userId = '+94771234567';
  const code = 'K7QF9-M2XHV-4TPJ8-C3WDR-N6YB0-A5ZE1';
  const chatId = '6f1c2d3e-4b5a-4c6d-8e7f-901a2b3c4d5e';
  const messageId = 'b0c1d2e3-f4a5-4b6c-8d7e-9f0a1b2c3d4e';
  final historyPrivate = Uint8List(32)..fillRange(0, 32, 0x11);
  final ephemeralPrivate = Uint8List(32)..fillRange(0, 32, 0x22);
  final nonce = Uint8List(12)..fillRange(0, 12, 0x33);
  final messageKey = Uint8List(32)..fillRange(0, 32, 0x44);
  final payload = utf8.encode('{"text":"Hi!"}');

  test('recovery code keys', () async {
    final normalized = RecoveryCode.normalize(code)!;
    final keys = await RecoveryCode.derive(normalized, userId);
    expect(
      base64Encode(keys.authKey),
      'e238i+if0/CF7nxD1CVpVt12A9G+1oQFf1Cx8F1LgIY=',
    );
    expect(
      base64Encode(keys.backup.publicKey),
      'ps8pZ75Gr1qrHw5MVO1412eS/e1IGMdm6KeoGovUhFI=',
    );
  });

  test('history key, copy and wrapped key', () async {
    final history = await X25519Keys.fromPrivateKey(historyPrivate);
    expect(
      base64Encode(history.publicKey),
      'e06Qm75//kTEZaIgA31gjuNYl9Me+XLwf3SJLLD3PxM=',
    );

    final copy = await encryptHistoryCopy(
      chatId: chatId,
      messageId: messageId,
      payload: payload,
      keys: [
        HistoryKey(
          userId: userId,
          keyVersion: 1,
          publicKey: history.publicKey,
          signature: Uint8List(64),
          signerSignalDeviceId: 1,
        ),
      ],
      messageKey: messageKey,
      nonce: nonce,
      ephemeralPrivateKey: ephemeralPrivate,
    );
    expect(
      copy['ciphertext'],
      'ATMzMzMzMzMzMzMzM1DSLbo00WFzEtARZ+qugeRJIvlWLA3dGsJNy8rDlw==',
    );
    final wrapped = (copy['keys'] as List).single as Map<String, dynamic>;
    expect(
      wrapped['wrappedKey'],
      'AQ+qaE7SiGe5f0pqLe5d+M6XTna3AY4/IqHEzyZ4Vw8gMzMzMzMzMzMzMzMz56B/OxDrK/'
      'dviin9hz/R6GZyLC/kAGSuXAWQpjn1UYOTURW3mS9oOaKyZoj+ujAE',
    );

    final opened = await decryptHistoryCopy(
      chatId: chatId,
      messageId: messageId,
      userId: userId,
      keyVersion: 1,
      historyPrivateKey: historyPrivate,
      wrappedKey: base64Decode(wrapped['wrappedKey'] as String),
      ciphertext: base64Decode(copy['ciphertext'] as String),
    );
    expect(utf8.decode(opened), '{"text":"Hi!"}');
  });

  test('a box only opens with the same key and context', () async {
    final recipient = await X25519Keys.generate();
    final box = await sealBox(
      plaintext: [1, 2, 3],
      recipientPublicKey: recipient.publicKey,
      context: SealContext.backup(userId),
    );
    expect(
      await openBox(
        box: box,
        privateKey: recipient.privateKey,
        context: SealContext.backup(userId),
      ),
      [1, 2, 3],
    );
    await expectLater(
      openBox(
        box: box,
        privateKey: recipient.privateKey,
        context: SealContext.backup('+94770000000'),
      ),
      throwsA(anything),
    );
  });

  test('recovery codes are typed forgivingly', () {
    final generated = RecoveryCode.generate();
    expect(generated, hasLength(30));
    expect(RecoveryCode.normalize(RecoveryCode.format(generated)), generated);
    expect(
      RecoveryCode.normalize('k7qf9 m2xhv 4tpj8 c3wdr n6ybo a5ze1'),
      'K7QF9M2XHV4TPJ8C3WDRN6YB0A5ZE1',
    );
    expect(RecoveryCode.normalize('too short'), isNull);
    expect(
      RecoveryCode.normalize('UUUUU-UUUUU-UUUUU-UUUUU-UUUUU-UUUUU'),
      isNull,
    );
  });

  test('keyrings round-trip', () {
    final keyring = Keyring(userId, {1: historyPrivate, 2: messageKey});
    final decoded = Keyring.decode(keyring.encode());
    expect(decoded.userId, userId);
    expect(decoded.keys[1], historyPrivate);
    expect(decoded.latestVersion, 2);
  });
}
