import 'dart:convert';

import 'package:chat_app/core/crypto/history_crypto.dart';
import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/devices_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Just enough of the ChatWBee API for two users with one device each:
/// keys, history keys and backups, and one 1:1 chat.
class FakeServer {
  final keys = <String, Map<String, dynamic>>{};
  final history = <String, _History>{};
  final messages = <Map<String, dynamic>>[];

  /// The next send answers `409 device_mismatch` once.
  bool mismatchOnce = false;
  int sendAttempts = 0;

  static const chatId = '6f1c2d3e-4b5a-4c6d-8e7f-901a2b3c4d5e';
  static const alice = '+94770000001';
  static const bob = '+94770000002';

  ApiClient clientFor(String userId) => ApiClient(
    baseUrl: 'https://test/api',
    httpClient: MockClient((request) async {
      final path = request.url.path.replaceFirst('/api', '');
      final body = request.body.isEmpty ? null : jsonDecode(request.body);
      final (status, json) = _handle(
        userId,
        request.method,
        path,
        request.url,
        body,
      );
      return http.Response(jsonEncode(json), status);
    }),
  );

  (int, Map<String, dynamic>) _handle(
    String userId,
    String method,
    String path,
    Uri url,
    Object? body,
  ) {
    final json = (body as Map?)?.cast<String, dynamic>() ?? const {};
    final mine = keys.putIfAbsent(userId, () => {'preKeys': <Object?>[]});
    final myHistory = history.putIfAbsent(userId, _History.new);

    switch ((method, path)) {
      case ('GET', '/keys/count'):
        return (200, _counts(mine));
      case ('PUT', '/keys'):
        if (json['identityKey'] != null) {
          mine
            ..['identityKey'] = json['identityKey']
            ..['registrationId'] = json['registrationId']
            ..['preKeys'] = <Object?>[];
        }
        if (json['signedPreKey'] != null) {
          mine['signedPreKey'] = json['signedPreKey'];
        }
        (mine['preKeys'] as List).addAll(json['preKeys'] as List? ?? const []);
        return (200, _counts(mine));
      case ('GET', '/history'):
        return (200, myHistory.status());
      case ('POST', '/history/keys'):
        final version = json['keyVersion'] as int;
        if (version != myHistory.highest + 1) {
          return (409, {'success': false, 'error': 'Wrong keyVersion'});
        }
        myHistory.keys.add({
          'keyVersion': version,
          'publicKey': json['publicKey'],
          'signature': json['signature'],
          'signerSignalDeviceId': 1,
        });
        myHistory.current = version;
        final backup = (json['backup'] as Map).cast<String, dynamic>();
        myHistory.backupBox = backup['box'] as String;
        myHistory.authKey = backup['authKey'] as String? ?? myHistory.authKey;
        return (200, {'success': true, 'keyVersion': version});
      case ('POST', '/history/backup/download'):
        if (json['authKey'] != myHistory.authKey) {
          return (
            401,
            {
              'success': false,
              'error': 'Wrong code',
              'code': 'recovery_code_incorrect',
              'attemptsLeft': 4,
            },
          );
        }
        return (
          200,
          {
            'success': true,
            'backup': {'box': myHistory.backupBox},
          },
        );
      case ('GET', '/devices'):
        return (
          200,
          {
            'devices': [
              {'deviceId': 'd-$userId', 'signalDeviceId': 1, 'role': 'primary'},
            ],
          },
        );
      case ('GET', '/chats/$chatId/devices'):
        final other = userId == alice ? bob : alice;
        return (
          200,
          {
            'devices': [
              {
                'userId': other,
                'signalDeviceId': 1,
                'registrationId': keys[other]?['registrationId'],
              },
            ],
            'historyKeys': [
              for (final user in [alice, bob])
                if (history[user]?.currentKey case final key?)
                  {...key, 'userId': user},
            ],
          },
        );
      case ('POST', '/chats/$chatId/messages'):
        sendAttempts++;
        if (mismatchOnce) {
          mismatchOnce = false;
          return (
            409,
            {'success': false, 'error': 'device_mismatch', 'staleDevices': []},
          );
        }
        final other = userId == alice ? bob : alice;
        final envelopes = (json['envelopes'] as List).cast<Map>();
        final copy = (json['history'] as Map).cast<String, dynamic>();
        final sealedFor = {
          for (final key in (copy['keys'] as List).cast<Map>())
            key['userId']: key,
        };
        // Exactly the chat's devices and history keys, or it's refused.
        expect(envelopes.single['userId'], other);
        expect(sealedFor.keys.toSet(), {alice, bob});
        for (final user in [alice, bob]) {
          expect(sealedFor[user]!['keyVersion'], history[user]!.current);
        }
        messages.add({
          'messageId': json['messageId'],
          'senderId': userId,
          'senderSignalDeviceId': 1,
          'envelopes': envelopes,
          'history': copy,
        });
        return (
          200,
          {
            'success': true,
            'messageId': json['messageId'],
            'id': messages.length,
            'timestamp': DateTime.now().toIso8601String(),
          },
        );
    }
    if (method == 'GET' && path.startsWith('/keys/')) {
      final owner = Uri.decodeComponent(path.substring('/keys/'.length));
      final theirs = keys[owner]!;
      final preKeys = theirs['preKeys'] as List;
      return (
        200,
        {
          'devices': [
            {
              'signalDeviceId': 1,
              'registrationId': theirs['registrationId'],
              'identityKey': theirs['identityKey'],
              'signedPreKey': theirs['signedPreKey'],
              'preKey': preKeys.isEmpty ? null : preKeys.removeAt(0),
            },
          ],
        },
      );
    }
    return (404, {'success': false, 'error': 'No route $method $path'});
  }

  static Map<String, dynamic> _counts(Map<String, dynamic> device) => {
    'success': true,
    'preKeys': (device['preKeys'] as List).length,
    'signedPreKeyId': (device['signedPreKey'] as Map?)?['keyId'],
  };

  /// The message as the server returns it to [userId]'s device.
  Map<String, dynamic> received(int index, String userId) {
    final message = messages[index];
    final envelope = (message['envelopes'] as List).cast<Map>().where(
      (e) => e['userId'] == userId,
    );
    final copy = (message['history'] as Map).cast<String, dynamic>();
    final mine = (copy['keys'] as List).cast<Map>().firstWhere(
      (key) => key['userId'] == userId,
    );
    return {
      ...message,
      'envelope': envelope.isEmpty
          ? null
          : {
              'type': envelope.first['type'],
              'content': envelope.first['content'],
            },
      'history': {
        'keyVersion': mine['keyVersion'],
        'wrappedKey': mine['wrappedKey'],
        'ciphertext': copy['ciphertext'],
      },
    };
  }
}

class _History {
  final keys = <Map<String, dynamic>>[];
  int? current;
  String? backupBox;
  String? authKey;

  int get highest => keys.isEmpty ? 0 : keys.last['keyVersion'] as int;

  Map<String, dynamic>? get currentKey => current == null
      ? null
      : keys.firstWhere((key) => key['keyVersion'] == current);

  Map<String, dynamic> status() => {
    'success': true,
    'setUp': current != null,
    'currentKeyVersion': current,
    'rotationNeeded': false,
    'backup': {'exists': backupBox != null},
    'keys': keys,
    'device': {'role': 'primary', 'keyringUpToDate': true},
  };
}

Account _account(String userId) => Account(
  user: User(id: userId, name: userId),
  status: AccountStatus.approved,
  device: const DeviceStatus(
    signalDeviceId: 1,
    role: DeviceRole.primary,
    pinStatus: PinStatus.unlocked,
  ),
);

E2eeRepository _phone(FakeServer server, String userId) => E2eeRepository(
  api: server.clientFor(userId),
  sessionStorage: SessionStorage(),
  storeVault: MemoryVault(),
  cacheVault: MemoryVault(),
);

Future<Map<String, dynamic>?> _read(
  E2eeRepository phone,
  FakeServer server,
  int index,
  String userId, {
  bool envelope = true,
}) {
  final message = server.received(index, userId);
  return phone.decrypt(
    _account(userId),
    chatId: FakeServer.chatId,
    messageId: message['messageId'] as String,
    senderId: message['senderId'] as String,
    senderSignalDeviceId: 1,
    envelope: envelope ? (message['envelope'] as Map?)?.cast() : null,
    history: (message['history'] as Map).cast(),
  );
}

void main() {
  const alice = FakeServer.alice;
  const bob = FakeServer.bob;
  final aliceCode = RecoveryCode.generate();
  final bobCode = RecoveryCode.generate();

  test('two phones talk end to end, and a reinstall reads history with '
      'the recovery code', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);

    // A new primary uploads keys, then sets history up with a new code.
    expect(
      await alicePhone.bootstrap(_account(alice)),
      isA<E2eeNeedsRecoverySetup>(),
    );
    expect(server.keys[alice]!['preKeys'], hasLength(100));
    await alicePhone.setUpHistory(_account(alice), aliceCode);
    expect(await alicePhone.bootstrap(_account(alice)), isA<E2eeReady>());

    expect(
      await bobPhone.bootstrap(_account(bob)),
      isA<E2eeNeedsRecoverySetup>(),
    );
    await bobPhone.setUpHistory(_account(bob), bobCode);

    // Alice writes first (a prekey message); a stale device list is
    // fixed by retrying with the same id.
    server.mismatchOnce = true;
    await alicePhone.send(
      _account(alice),
      chatId: FakeServer.chatId,
      messageId: 'b0c1d2e3-f4a5-4b6c-8d7e-9f0a1b2c3d4e',
      payload: {'text': 'Hi Bob'},
    );
    expect(server.sendAttempts, 2);
    expect(server.messages, hasLength(1));
    expect(
      (server.messages.single['envelopes'] as List).single['type'],
      'prekey',
    );
    expect(server.keys[alice]!['preKeys'], hasLength(100));
    expect(server.keys[bob]!['preKeys'], hasLength(99));

    expect(await _read(bobPhone, server, 0, bob), {'text': 'Hi Bob'});

    // Bob answers on the same session.
    await bobPhone.send(
      _account(bob),
      chatId: FakeServer.chatId,
      messageId: 'c1d2e3f4-a5b6-4c7d-8e9f-0a1b2c3d4e5f',
      payload: {'text': 'Hi Alice'},
    );
    expect((server.messages[1]['envelopes'] as List).single['type'], 'whisper');
    expect(await _read(alicePhone, server, 1, alice), {'text': 'Hi Alice'});

    // Bob reinstalls too and restores from his backup.
    final bobAgain = _phone(server, bob);
    expect(
      await bobAgain.bootstrap(_account(bob)),
      isA<E2eeNeedsRecoveryCode>(),
    );
    await bobAgain.restore(_account(bob), bobCode, becomePrimary: false);

    // Alice reinstalls: new Signal identity, no keyring.
    final reinstalled = _phone(server, alice);
    expect(
      await reinstalled.bootstrap(_account(alice)),
      isA<E2eeNeedsRecoveryCode>(),
    );
    await expectLater(
      reinstalled.restore(
        _account(alice),
        RecoveryCode.generate(),
        becomePrimary: false,
      ),
      throwsA(
        isA<E2eeException>()
            .having((e) => e.code, 'code', 'recovery_code_incorrect')
            .having((e) => e.message, 'message', contains('4 tries left')),
      ),
    );
    await reinstalled.restore(
      _account(alice),
      RecoveryCode.format(aliceCode).toLowerCase(),
      becomePrimary: false,
    );
    // A new key version, signed by the new identity.
    expect(server.history[alice]!.current, 2);
    expect(await reinstalled.bootstrap(_account(alice)), isA<E2eeReady>());

    for (final index in [0, 1]) {
      expect(
        await _read(reinstalled, server, index, alice, envelope: false),
        isNotNull,
      );
    }
    expect(await _read(reinstalled, server, 0, alice, envelope: false), {
      'text': 'Hi Bob',
    });
    expect(await _read(bobAgain, server, 0, bob, envelope: false), {
      'text': 'Hi Bob',
    });
  });

  test('a phone with history never sets it up again over it', () async {
    final server = FakeServer();
    final phone = _phone(server, alice);
    await phone.bootstrap(_account(alice));
    await phone.setUpHistory(_account(alice), aliceCode);

    // As in the empty app after a wrong PIN: no history, no backup.
    server.history[alice] = _History();
    expect(await phone.bootstrap(_account(alice)), isA<E2eeReady>());
  });

  test('link QR codes carry a 32-byte key the server must echo', () {
    final key = List<int>.generate(32, (i) => i + 200);
    final text =
        'chatwbee://link?v=1&id=abc&key='
        '${base64Url.encode(key).replaceAll('=', '')}';
    final code = LinkQrCode.parse(text)!;
    expect(code.linkId, 'abc');
    expect(code.matches(base64Encode(key)), isTrue);
    expect(code.matches(base64Encode([...key.skip(1), 0])), isFalse);
    expect(LinkQrCode.parse('chatwbee://link?v=1&id=abc&key=AAAA'), isNull);
    expect(LinkQrCode.parse('https://example.com'), isNull);
  });
}
