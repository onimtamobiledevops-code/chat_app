import 'dart:convert';
import 'dart:typed_data';

import 'package:chat_app/core/crypto/history_crypto.dart';
import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/call_key.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/devices_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:chat_app/features/conversation/providers/conversation_provider.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

/// Just enough of the ChatWBee API for two users with one device each:
/// keys, history keys and backups, and one 1:1 chat.
class FakeServer {
  final keys = <String, Map<String, dynamic>>{};
  final history = <String, _History>{};
  final messages = <Map<String, dynamic>>[];

  /// The next send answers `409 device_mismatch` once.
  bool mismatchOnce = false;

  /// The chat's disappearing messages timer: messages sent get an
  /// `expiresAt`.
  int disappearingSeconds = 0;
  int sendAttempts = 0;

  static const chatId = '6f1c2d3e-4b5a-4c6d-8e7f-901a2b3c4d5e';

  /// Another chat with the same two people, to forward to.
  static const otherChatId = '8b2d3e4f-5a6b-4c7d-8e9f-0a1b2c3d4e5f';

  /// The Signal device id of each user's phone, if not 1: another phone
  /// gets another one.
  final phones = <String, int>{};
  int phoneOf(String userId) => phones[userId] ?? 1;

  /// How many times a chat's devices were asked for.
  int deviceFetches = 0;

  /// How many times a message was asked for with its history copy.
  int historyFetches = 0;

  /// Each user's devices besides their primary phone, for `GET /devices`.
  final otherDevices = <String, List<Map<String, dynamic>>>{};

  /// The next forward answers `409 device_mismatch` for its first target.
  bool forwardMismatchOnce = false;
  int forwardAttempts = 0;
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
          'signerSignalDeviceId': phoneOf(userId),
        });
        myHistory
          ..current = version
          ..rotationNeeded = false
          ..keyrings = (json['keyrings'] as List? ?? const []).cast();
        final backup = (json['backup'] as Map).cast<String, dynamic>();
        myHistory.backupBox = backup['box'] as String;
        myHistory.backupChanged();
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
              {
                'deviceId': 'd-$userId',
                'signalDeviceId': phoneOf(userId),
                'role': 'primary',
              },
              ...?otherDevices[userId],
            ],
          },
        );
      case ('GET', '/chats/$chatId/devices') ||
          ('GET', '/chats/$otherChatId/devices'):
        final other = userId == alice ? bob : alice;
        deviceFetches++;
        return (
          200,
          {
            'devices': [
              {
                'userId': other,
                'signalDeviceId': phoneOf(other),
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
        final expiresAt = disappearingSeconds > 0
            ? DateTime.now()
                  .add(Duration(seconds: disappearingSeconds))
                  .toUtc()
                  .toIso8601String()
            : null;
        messages.add({
          'messageId': json['messageId'],
          'senderId': userId,
          'senderSignalDeviceId': phoneOf(userId),
          'type': json['type'] ?? 'text',
          'envelopes': envelopes,
          'history': copy,
          'mentions': ?json['mentions'],
          'replyToMessageId': ?json['replyToMessageId'],
          if (json['viewOnce'] == true) 'viewOnce': true,
          'expiresAt': expiresAt,
        });
        return (
          200,
          {
            'success': true,
            'messageId': json['messageId'],
            'id': messages.length,
            'timestamp': DateTime.now().toIso8601String(),
            'expiresAt': expiresAt,
          },
        );
    }
    // A view once message, a single time per recipient.
    final open = RegExp(
      r'^/chats/[^/]+/messages/([^/]+)/open$',
    ).firstMatch(path);
    if (method == 'POST' && open != null) {
      final index = messages.indexWhere((m) => m['messageId'] == open.group(1));
      if (index == -1 || messages[index]['viewOnce'] != true) {
        return (404, {'success': false, 'error': 'Not found'});
      }
      final message = messages[index];
      if (message['senderId'] == userId) {
        return (403, {'success': false, 'error': 'Your own message'});
      }
      final openedBy = viewOnceOpened.putIfAbsent(
        message['messageId'] as String,
        () => {},
      );
      if (!openedBy.add(userId)) {
        return (410, {'success': false, 'error': 'Already opened'});
      }
      final content = received(index, userId, open: true);
      return (
        200,
        {
          'envelope': content['envelope'],
          'history': content['history'],
          'attachments': const [],
        },
      );
    }
    // One message, as the server sends it: the history copy only when
    // there's no envelope, or when asked for.
    final one = RegExp(r'^/chats/[^/]+/messages/([^/]+)$').firstMatch(path);
    if (method == 'GET' && one != null) {
      final index = messages.indexWhere((m) => m['messageId'] == one.group(1));
      if (index == -1) return (404, {'success': false, 'error': 'Not found'});
      final withHistory = url.queryParameters['includeHistory'] == 'true';
      if (withHistory) historyFetches++;
      final message = received(index, userId);
      return (
        200,
        {
          'success': true,
          'message': {
            ...message,
            'history': message['envelope'] == null || withHistory
                ? message['history']
                : null,
          },
        },
      );
    }
    final edit = RegExp(
      r'^/chats/[^/]+/messages/([^/]+)/edit$',
    ).firstMatch(path);
    if (method == 'PATCH' && edit != null) {
      final message = messages.firstWhere(
        (m) => m['messageId'] == edit.group(1),
      );
      expect(message['senderId'], userId, reason: 'Only the sender edits');
      message
        ..['envelopes'] = (json['envelopes'] as List).cast<Map>()
        ..['history'] = (json['history'] as Map).cast<String, dynamic>()
        ..['isEdited'] = true
        ..['editedAt'] = DateTime.now().toIso8601String();
      return (200, {'success': true});
    }
    final forward = RegExp(
      r'^/chats/[^/]+/messages/([^/]+)/forward$',
    ).firstMatch(path);
    if (method == 'POST' && forward != null) {
      forwardAttempts++;
      final results = <Map<String, dynamic>>[];
      for (final target in (json['targets'] as List).cast<Map>()) {
        if (forwardMismatchOnce) {
          forwardMismatchOnce = false;
          results.add({
            'chatId': target['chatId'],
            'success': false,
            'status': 409,
            'error': 'device_mismatch',
            'staleDevices': [],
          });
          continue;
        }
        messages.add({
          'messageId': target['messageId'],
          'chatId': target['chatId'],
          'senderId': userId,
          'senderSignalDeviceId': phoneOf(userId),
          'envelopes': (target['envelopes'] as List).cast<Map>(),
          'history': (target['history'] as Map).cast<String, dynamic>(),
        });
        results.add({
          'chatId': target['chatId'],
          'success': true,
          'messageId': target['messageId'],
        });
      }
      return (200, {'success': true, 'results': results});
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
              'signalDeviceId': phoneOf(owner),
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

  /// Who opened each view once message, by id.
  final viewOnceOpened = <String, Set<String>>{};

  /// The message as the server returns it to [userId]'s device. View once
  /// comes without its content, unless being [open]ed.
  Map<String, dynamic> received(int index, String userId, {bool open = false}) {
    final message = messages[index];
    if (message['viewOnce'] == true && !open) {
      final openedBy = viewOnceOpened[message['messageId']] ?? const {};
      return {
        for (final MapEntry(:key, :value) in message.entries)
          if (!const {'envelopes', 'history'}.contains(key)) key: value,
        'envelope': null,
        'history': null,
        'viewOnceOpened': message['senderId'] == userId
            ? openedBy.isNotEmpty
            : openedBy.contains(userId),
      };
    }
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

  /// A device that could read history was removed.
  bool rotationNeeded = false;

  /// The keyrings sent with the newest key, one per linked device.
  List<Map<String, dynamic>> keyrings = const [];

  /// When [backupBox] last changed.
  DateTime? backupUpdatedAt;
  static var _changes = 0;

  void backupChanged() => backupUpdatedAt = DateTime.utc(
    2026,
    12,
    9,
    10,
  ).add(Duration(minutes: ++_changes));

  int get highest => keys.isEmpty ? 0 : keys.last['keyVersion'] as int;

  Map<String, dynamic>? get currentKey => current == null
      ? null
      : keys.firstWhere((key) => key['keyVersion'] == current);

  Map<String, dynamic> status() => {
    'success': true,
    'setUp': current != null,
    'currentKeyVersion': current,
    'rotationNeeded': rotationNeeded,
    'backup': {
      'exists': backupBox != null,
      'updatedAt': backupUpdatedAt?.toIso8601String(),
    },
    'keys': keys,
    'device': {'role': 'primary', 'keyringUpToDate': true},
  };
}

Account _account(
  String userId, {
  DeviceRole role = DeviceRole.primary,
  int signalDeviceId = 1,
}) => Account(
  user: User(id: userId, name: userId),
  status: AccountStatus.approved,
  device: DeviceStatus(
    signalDeviceId: signalDeviceId,
    role: role,
    pinStatus: PinStatus.unlocked,
  ),
);

E2eeRepository _phone(
  FakeServer server,
  String userId, {
  MemoryVault? kept,
  MemoryVault? store,
}) => E2eeRepository(
  api: server.clientFor(userId),
  sessionStorage: SessionStorage(),
  storeVault: store ?? MemoryVault(),
  cacheVault: MemoryVault(),
  keptKeyringVault: kept ?? MemoryVault(),
);

/// Sends nothing: keeps each payload, for a chat of [devices] devices.
class _CountedDevices extends E2eeRepository {
  _CountedDevices(this.devices)
    : super(
        api: ApiClient(),
        sessionStorage: SessionStorage(),
        storeVault: MemoryVault(),
        cacheVault: MemoryVault(),
      );

  final int devices;
  final payloads = <Map<String, dynamic>>[];

  @override
  Future<int> deviceCount(String chatId) async => devices;

  @override
  Future<SentMessage> send(
    Account account, {
    required String chatId,
    required String messageId,
    required Map<String, dynamic> payload,
    String type = 'text',
    String? replyToMessageId,
    List<String> attachmentIds = const [],
    List<String> mentions = const [],
    bool viewOnce = false,
  }) async {
    payloads.add(payload);
    return SentMessage(messageId, 1, DateTime.now());
  }
}

/// What the server does when [userId]'s primary logs out: its keys go,
/// and the history key it signed is retired.
void _logOut(FakeServer server, String userId) {
  server.keys[userId] = {'preKeys': <Object?>[]};
  server.history[userId]!.current = null;
}

Future<Map<String, dynamic>?> _read(
  E2eeRepository phone,
  FakeServer server,
  int index,
  String userId, {
  bool envelope = true,
  bool anyVersion = false,
}) {
  final message = server.received(index, userId);
  return phone.decrypt(
    _account(userId),
    chatId: message['chatId'] as String? ?? FakeServer.chatId,
    messageId: message['messageId'] as String,
    senderId: message['senderId'] as String,
    senderSignalDeviceId: message['senderSignalDeviceId'] as int,
    envelope: envelope ? (message['envelope'] as Map?)?.cast() : null,
    history: (message['history'] as Map).cast(),
    editedAt: message['editedAt'] as String?,
    anyVersion: anyVersion,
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

  test("a link's preview goes inside the message; an edit that takes the "
      'link out drops it', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    await alicePhone.bootstrap(_account(alice));
    await alicePhone.setUpHistory(_account(alice), aliceCode);
    await bobPhone.bootstrap(_account(bob));
    await bobPhone.setUpHistory(_account(bob), bobCode);
    ChatWBeeChatRepository chatsOf(String user, E2eeRepository phone) {
      final api = server.clientFor(user);
      return ChatWBeeChatRepository(
        api: api,
        e2ee: phone,
        attachments: AttachmentRepository(api),
        account: () => _account(user),
      );
    }

    const messageId = 'b1c2d3e4-f5a6-4b7c-8d9e-0f1a2b3c4d5e';
    final sent = Message(
      id: messageId,
      text: 'Menu: https://ballys.lk/menu',
      time: DateTime.now(),
      isMe: true,
      link: MessageLink(
        url: 'https://ballys.lk/menu',
        title: 'Ballys menu',
        siteName: 'Ballys',
        image: Uint8List.fromList([1, 2, 3]),
        smallImage: Uint8List.fromList([4, 5, 6]),
        icon: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]),
      ),
    );
    final fetches = server.deviceFetches;
    await chatsOf(alice, alicePhone).send(FakeServer.chatId, sent);
    // The chat's devices, asked for once: how many, then who.
    expect(server.deviceFetches, fetches + 1);
    // Nothing about the link reaches the server in the clear.
    expect(jsonEncode(server.messages.single), isNot(contains('ballys')));

    final bobs = chatsOf(bob, bobPhone);
    final received = await bobs.fetchMessage(FakeServer.chatId, messageId);
    expect(received?.link?.title, 'Ballys menu');
    expect(received?.link?.image, [1, 2, 3]);
    expect(received?.link?.icon, [0x89, 0x50, 0x4E, 0x47]);
    // A chat of 2 devices: the sharp picture.
    expect(await bobPhone.payloadOf(messageId), {
      'text': 'Menu: https://ballys.lk/menu',
      'preview': {
        'url': 'https://ballys.lk/menu',
        'title': 'Ballys menu',
        'siteName': 'Ballys',
        'thumbnail': 'data:image/jpeg;base64,AQID',
        'icon': 'data:image/png;base64,iVBORw==',
      },
    });

    final alices = chatsOf(alice, alicePhone);
    const stillThere = 'New menu: https://ballys.lk/menu';
    await alices.edit(FakeServer.chatId, sent, stillThere);
    final kept = await bobs.fetchMessage(FakeServer.chatId, messageId);
    expect(kept?.text, stillThere);
    expect(kept?.link?.title, 'Ballys menu');

    await alices.edit(FakeServer.chatId, sent, 'Closed');
    final edited = await bobs.fetchMessage(FakeServer.chatId, messageId);
    expect(edited?.text, 'Closed');
    expect(edited?.link, isNull);
  });

  test("a chat of more than 40 devices gets the link's small picture", () async {
    for (final (devices, picture) in [(40, 1), (41, 4)]) {
      final phone = _CountedDevices(devices);
      final chats = ChatWBeeChatRepository(
        api: ApiClient(),
        e2ee: phone,
        attachments: AttachmentRepository(ApiClient()),
        account: () => _account(alice),
      );
      final sent = await chats.send(
        FakeServer.chatId,
        Message(
          id: 'c2d3e4f5-a6b7-4c8d-9e0f-1a2b3c4d5e6f',
          text: 'https://ballys.lk',
          time: DateTime.now(),
          isMe: true,
          link: MessageLink(
            url: 'https://ballys.lk',
            title: 'Ballys',
            image: Uint8List.fromList([1, 2, 3]),
            smallImage: Uint8List.fromList([4, 5, 6]),
          ),
        ),
      );
      final preview = phone.payloads.single['preview'] as Map;
      expect(
        preview['thumbnail'],
        'data:image/jpeg;base64,${base64Encode([picture, picture + 1, picture + 2])}',
        reason: '$devices devices',
      );
      // Shown here as the others see it.
      expect(sent.link!.image, [picture, picture + 1, picture + 2]);
    }
  });

  test('a reply without its quote, as ChatWBee Web writes it, says which '
      'message it answers', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    for (final (phone, user, code) in [
      (alicePhone, alice, aliceCode),
      (bobPhone, bob, bobCode),
    ]) {
      await phone.bootstrap(_account(user));
      await phone.setUpHistory(_account(user), code);
    }
    const messageId = 'd3e4f5a6-b7c8-4d9e-8f1a-2b3c4d5e6f70';
    await alicePhone.send(
      _account(alice),
      chatId: FakeServer.chatId,
      messageId: messageId,
      payload: {'text': 'Yes!'},
      type: 'text',
      replyToMessageId: 'question',
    );
    final api = server.clientFor(bob);
    final received = await ChatWBeeChatRepository(
      api: api,
      e2ee: bobPhone,
      attachments: AttachmentRepository(api),
      account: () => _account(bob),
    ).fetchMessage(FakeServer.chatId, messageId);
    expect(received?.text, 'Yes!');
    expect(received?.replyTo?.messageId, 'question');
    expect(received?.replyTo?.isBare, isTrue);
  });

  test('a view once message reaches the other phone without its content, '
      'opens a single time, and no phone keeps it', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    for (final (phone, user, code) in [
      (alicePhone, alice, aliceCode),
      (bobPhone, bob, bobCode),
    ]) {
      await phone.bootstrap(_account(user));
      await phone.setUpHistory(_account(user), code);
    }
    ChatWBeeChatRepository chatsOf(String user, E2eeRepository phone) {
      final api = server.clientFor(user);
      return ChatWBeeChatRepository(
        api: api,
        e2ee: phone,
        attachments: AttachmentRepository(api),
        account: () => _account(user),
      );
    }

    final alices = chatsOf(alice, alicePhone);
    final bobs = chatsOf(bob, bobPhone);
    const messageId = 'e4f5a6b7-c8d9-4e0f-9a1b-2c3d4e5f6a7b';
    final sent = await alices.send(
      FakeServer.chatId,
      Message(
        id: messageId,
        text: 'The code is *4821*',
        time: DateTime.now(),
        isMe: true,
        senderId: alice,
        viewOnce: const ViewOnce(),
      ),
    );
    // Sent like any message, but the sender's phone forgets what it said.
    expect(server.messages.single['viewOnce'], isTrue);
    expect(server.messages.single['type'], 'text');
    expect(sent.kind, MessageKind.viewOnce);
    expect(sent.text, isNot(contains('4821')));
    expect(sent.preview, 'View once message');
    expect(await alicePhone.payloadOf(messageId), isNull);

    final card = (await bobs.fetchMessage(FakeServer.chatId, messageId))!;
    expect(card.kind, MessageKind.viewOnce);
    expect(card.isViewOnce, isTrue);
    expect(card.isReadable, isFalse);
    expect(card.viewOnce?.opened, isFalse);
    expect(card.viewOnce?.senderDevice, 1);
    expect(await bobPhone.payloadOf(messageId), isNull);

    // The sender can't open their own.
    await expectLater(
      alices.openViewOnce(FakeServer.chatId, sent),
      throwsA(isA<ViewOnceException>()),
    );

    final content = await bobs.openViewOnce(FakeServer.chatId, card);
    expect(content.text, 'The code is *4821*');
    expect(content.attachment, isNull);
    // Read, but kept nowhere.
    expect(await bobPhone.payloadOf(messageId), isNull);

    await expectLater(
      bobs.openViewOnce(FakeServer.chatId, card),
      throwsA(isA<ViewOnceException>().having((e) => e.used, 'used', isTrue)),
    );
    for (final chats in [alices, bobs]) {
      final now = await chats.fetchMessage(FakeServer.chatId, messageId);
      expect(now?.viewOnce?.opened, isTrue);
      expect(now?.text, isNot(contains('4821')));
    }
  });

  test("a call's key reaches the others' phones, and the sender's, as a "
      "message that isn't shown", () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    for (final (phone, user, code) in [
      (alicePhone, alice, aliceCode),
      (bobPhone, bob, bobCode),
    ]) {
      await phone.bootstrap(_account(user));
      await phone.setUpHistory(_account(user), code);
    }
    ChatWBeeChatRepository chatsOf(String user, E2eeRepository phone) {
      final api = server.clientFor(user);
      return ChatWBeeChatRepository(
        api: api,
        e2ee: phone,
        attachments: AttachmentRepository(api),
        account: () => _account(user),
      );
    }

    final key = CallKey.create('call-1');
    final alices = chatsOf(alice, alicePhone);
    final bobs = chatsOf(bob, bobPhone);
    await alices.sendCallKey(FakeServer.chatId, key);
    for (final chats in [alices, bobs]) {
      final message = await chats.fetchMessage(
        FakeServer.chatId,
        CallKey.messageIdFor('call-1', FakeServer.chatId),
      );
      expect(message?.kind, MessageKind.callKey);
      expect(message?.callKey?.callId, 'call-1');
      expect(message?.callKey?.secret, key.secret);
      expect(message?.preview, CallKey.preview);
      expect(message?.isReadable, isFalse);
      expect(message?.hasTicks, isFalse);
      expect(ConversationState(messages: [message!]).shown, isEmpty);
    }
  });

  test('a reply to a status says which one only inside the message, also '
      'after an edit, but not when forwarded', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    for (final (phone, user, code) in [
      (alicePhone, alice, aliceCode),
      (bobPhone, bob, bobCode),
    ]) {
      await phone.bootstrap(_account(user));
      await phone.setUpHistory(_account(user), code);
    }
    ChatWBeeChatRepository chatsOf(String user, E2eeRepository phone) {
      final api = server.clientFor(user);
      return ChatWBeeChatRepository(
        api: api,
        e2ee: phone,
        attachments: AttachmentRepository(api),
        account: () => _account(user),
      );
    }

    final alices = chatsOf(alice, alicePhone);
    final bobs = chatsOf(bob, bobPhone);
    const messageId = 'c2d3e4f5-a6b7-4c8d-9e0f-1a2b3c4d5e6f';
    final sent = Message(
      id: messageId,
      text: 'Lovely!',
      time: DateTime.now(),
      isMe: true,
      statusReply: StatusReply(
        statusId: 'status-1',
        ownerId: bob,
        text: 'Beach day',
      ),
    );
    await alices.send(FakeServer.chatId, sent);
    final clear = jsonEncode(server.messages.single);
    expect(clear, isNot(contains('status-1')));
    expect(clear, isNot(contains('Beach')));

    Future<StatusReply?> read(String id) async =>
        (await bobs.fetchMessage(FakeServer.chatId, id))?.statusReply;
    final received = await read(messageId);
    expect(received?.ownerId, bob);
    expect(received?.text, 'Beach day');

    await alices.edit(FakeServer.chatId, sent, 'So lovely!');
    expect((await read(messageId))?.text, 'Beach day');

    final failed = await alices.forward(FakeServer.chatId, sent, [
      FakeServer.otherChatId,
    ]);
    expect(failed, isEmpty);
    final last = server.messages.length - 1;
    expect(last, 1);
    expect(await _read(bobPhone, server, last, bob), {'text': 'So lovely!'});
  });

  test('a disappearing message is forgotten on each phone when its time '
      'comes, edited or not, even if its chat is never opened again', () async {
    final server = FakeServer()..disappearingSeconds = 3600;
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    for (final (phone, user, code) in [
      (alicePhone, alice, aliceCode),
      (bobPhone, bob, bobCode),
    ]) {
      await phone.bootstrap(_account(user));
      await phone.setUpHistory(_account(user), code);
    }
    ChatWBeeChatRepository chatsOf(String user, E2eeRepository phone) {
      final api = server.clientFor(user);
      return ChatWBeeChatRepository(
        api: api,
        e2ee: phone,
        attachments: AttachmentRepository(api),
        account: () => _account(user),
      );
    }

    final alices = chatsOf(alice, alicePhone);
    final bobs = chatsOf(bob, bobPhone);
    const soon = 'a7b8c9d0-e1f2-4a3b-8c4d-5e6f7a8b9c0d';
    final sent = await alices.send(
      FakeServer.chatId,
      Message(
        id: soon,
        text: 'Gone in an hour',
        time: DateTime.now(),
        isMe: true,
      ),
    );
    // As the server says.
    final expiresAt = sent.expiresAt!;
    expect(
      expiresAt.difference(DateTime.now()).inMinutes,
      inInclusiveRange(59, 60),
    );
    final received = await bobs.fetchMessage(FakeServer.chatId, soon);
    expect(received?.text, 'Gone in an hour');
    expect(received?.expiresAt?.isAtSameMomentAs(expiresAt), isTrue);
    for (final phone in [alicePhone, bobPhone]) {
      expect((await phone.nextExpiry())?.isAtSameMomentAs(expiresAt), isTrue);
      expect(await phone.forgetExpired(), isEmpty);
    }

    // An edit doesn't make it stay; the time is kept out of the payload.
    await alices.edit(FakeServer.chatId, sent, 'Gone soon');
    expect(await alicePhone.payloadOf(soon), {'text': 'Gone soon'});
    expect(
      (await alicePhone.nextExpiry())?.isAtSameMomentAs(expiresAt),
      isTrue,
    );

    // Sent before the timer: it stays.
    server.disappearingSeconds = 0;
    const stays = 'b8c9d0e1-f2a3-4b4c-9d5e-6f7a8b9c0d1e';
    final kept = await alices.send(
      FakeServer.chatId,
      Message(
        id: stays,
        text: 'Here to stay',
        time: DateTime.now(),
        isMe: true,
      ),
    );
    expect(kept.expiresAt, isNull);
    await bobs.fetchMessage(FakeServer.chatId, stays);

    final later = DateTime.now().add(const Duration(hours: 2));
    for (final phone in [alicePhone, bobPhone]) {
      await withClock(Clock.fixed(later), () async {
        expect(await phone.forgetExpired(), [
          (messageId: soon, chatId: FakeServer.chatId),
        ]);
      });
      expect(await phone.payloadOf(soon), isNull);
      expect(await phone.payloadOf(stays), isNotNull);
      expect(await phone.nextExpiry(), isNull);
    }

    // A guess from a push is put right when the message is read.
    await bobPhone.noteExpiry(stays, DateTime.now());
    expect(await bobPhone.nextExpiry(), isNotNull);
    await bobs.fetchMessage(FakeServer.chatId, stays);
    expect(await bobPhone.nextExpiry(), isNull);
  });

  test("each phone remembers which chat a message is in, to forget a "
      'deleted chat', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    for (final (phone, user, code) in [
      (alicePhone, alice, aliceCode),
      (bobPhone, bob, bobCode),
    ]) {
      await phone.bootstrap(_account(user));
      await phone.setUpHistory(_account(user), code);
    }
    const id = 'e3f4a5b6-c7d8-4e9f-8a0b-1c2d3e4f5a6b';
    await alicePhone.send(
      _account(alice),
      chatId: FakeServer.chatId,
      messageId: id,
      payload: {'text': 'Bye'},
    );
    expect(await _read(bobPhone, server, 0, bob), {'text': 'Bye'});
    // The chat it's in stays inside the phone.
    expect(await alicePhone.payloadOf(id), {'text': 'Bye'});
    expect(await bobPhone.payloadOf(id), {'text': 'Bye'});

    expect(await bobPhone.forgetChat('another-chat'), isEmpty);
    expect(await bobPhone.forgetChat(FakeServer.chatId), [id]);
    expect(await bobPhone.payloadOf(id), isNull);
    expect(await alicePhone.forgetChat(FakeServer.chatId), [id]);
  });

  test('an edit and a forward are encrypted again for every device', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    for (final (phone, user, code) in [
      (alicePhone, alice, aliceCode),
      (bobPhone, bob, bobCode),
    ]) {
      await phone.bootstrap(_account(user));
      await phone.setUpHistory(_account(user), code);
    }

    const id = 'd2e3f4a5-b6c7-4d8e-9f0a-1b2c3d4e5f60';
    await alicePhone.send(
      _account(alice),
      chatId: FakeServer.chatId,
      messageId: id,
      payload: {'text': 'See you at 5'},
      mentions: [bob],
    );
    expect(await _read(bobPhone, server, 0, bob), {'text': 'See you at 5'});
    // Who's mentioned goes in the clear, for the "mentioned you" push.
    expect(server.messages[0]['mentions'], [bob]);

    await alicePhone.edit(
      _account(alice),
      chatId: FakeServer.chatId,
      messageId: id,
      payload: {'text': 'See you at 6'},
    );
    expect(await alicePhone.payloadOf(id), {'text': 'See you at 6'});
    // Bob's remembered text gives way once the message says it was edited.
    expect(await _read(bobPhone, server, 0, bob), {'text': 'See you at 6'});
    expect(await _read(bobPhone, server, 0, bob), {'text': 'See you at 6'});
    expect(await _read(bobPhone, server, 0, bob, anyVersion: true), {
      'text': 'See you at 6',
    });
    // The history copy was replaced too.
    final aliceAgain = _phone(server, alice);
    await aliceAgain.bootstrap(_account(alice));
    await aliceAgain.restore(_account(alice), aliceCode, becomePrimary: false);
    expect(await _read(aliceAgain, server, 0, alice, envelope: false), {
      'text': 'See you at 6',
    });

    // Bob forwards it to another chat; the first try names a new device,
    // so only that target is sent again.
    server.forwardMismatchOnce = true;
    const forwardId = 'e3f4a5b6-c7d8-4e9f-8a1b-2c3d4e5f6071';
    final failed = await bobPhone.forward(
      _account(bob),
      chatId: FakeServer.chatId,
      messageId: id,
      payload: (await bobPhone.payloadOf(id))!,
      targets: {FakeServer.otherChatId: forwardId},
    );
    expect(failed, isEmpty);
    expect(server.forwardAttempts, 2);
    final last = server.messages.length - 1;
    expect(server.messages[last]['messageId'], forwardId);
    // Encrypted for Alice's reinstalled phone, whose new keys Bob picked
    // up from the device list...
    expect(await _read(aliceAgain, server, last, alice), {
      'text': 'See you at 6',
    });
    // ...with a history copy sealed for the other chat and the new id.
    await aliceAgain.forgetMessage(forwardId);
    expect(await _read(aliceAgain, server, last, alice, envelope: false), {
      'text': 'See you at 6',
    });
  });

  test('the longest text fits in what the server takes; a longer one '
      'is refused before it is sent', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    for (final (phone, user, code) in [
      (alicePhone, alice, aliceCode),
      (bobPhone, bob, bobCode),
    ]) {
      await phone.bootstrap(_account(user));
      await phone.setUpHistory(_account(user), code);
    }

    // Sinhala: 3 bytes a letter in UTF-8.
    final longest = 'අ' * (Message.maxTextBytes ~/ 3);
    expect(Message.fits(longest), isTrue);
    expect(Message.fits('$longestඅ'), isFalse);
    await alicePhone.send(
      _account(alice),
      chatId: FakeServer.chatId,
      messageId: 'e1f2a3b4-c5d6-4e7f-8a9b-0c1d2e3f4a5b',
      // The first message to Bob: the larger PreKeyWhisperMessage.
      payload: {
        'text': longest,
        'mentions': [
          {'userId': bob, 'name': 'Bob'},
        ],
      },
    );
    // 256 KB, read as small as it could be meant.
    const serverTakes = 256 * 1000;
    final sent = server.messages.single;
    final envelope = (sent['envelopes'] as List).single as Map;
    expect((envelope['content'] as String).length, lessThan(serverTakes));
    final history = sent['history'] as Map;
    expect((history['ciphertext'] as String).length, lessThan(serverTakes));
    expect((await _read(bobPhone, server, 0, bob))!['text'], longest);

    await expectLater(
      alicePhone.send(
        _account(alice),
        chatId: FakeServer.chatId,
        messageId: 'f2a3b4c5-d6e7-4f8a-9b0c-1d2e3f4a5b6c',
        payload: {'text': 'x' * (E2eeRepository.maxPayloadBytes + 1)},
      ),
      throwsA(
        isA<E2eeException>().having((e) => e.code, 'code', 'message_too_long'),
      ),
    );
    expect(server.messages, hasLength(1));
  });

  test('an envelope that no longer opens is read from the history copy, '
      'fetched only then', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    await alicePhone.bootstrap(_account(alice));
    await alicePhone.setUpHistory(_account(alice), aliceCode);
    await bobPhone.bootstrap(_account(bob));
    await bobPhone.setUpHistory(_account(bob), bobCode);
    await alicePhone.send(
      _account(alice),
      chatId: FakeServer.chatId,
      messageId: 'e1f2a3b4-c5d6-4e7f-8a9b-0c1d2e3f4a5b',
      payload: {'text': 'Are you coming?'},
    );

    // As the server sends it: an envelope, so no history copy.
    final message = server.received(0, bob);
    var fetches = 0;
    Future<Map<String, dynamic>?> read() => bobPhone.decrypt(
      _account(bob),
      chatId: FakeServer.chatId,
      messageId: message['messageId'] as String,
      senderId: alice,
      senderSignalDeviceId: 1,
      envelope: (message['envelope'] as Map).cast(),
      fetchHistory: () async {
        fetches++;
        return (message['history'] as Map).cast();
      },
    );

    expect(await read(), {'text': 'Are you coming?'});
    expect(fetches, 0);

    // The text was lost (e.g. the app was killed before saving it): the
    // envelope has been used up, so the history copy is fetched instead.
    await bobPhone.forgetMessage(message['messageId'] as String);
    expect(await read(), {'text': 'Are you coming?'});
    expect(fetches, 1);

    // ...and remembered: it isn't fetched again.
    expect(await read(), {'text': 'Are you coming?'});
    expect(fetches, 1);

    // Without a history copy it can't be shown.
    await bobPhone.forgetMessage(message['messageId'] as String);
    final locked = await bobPhone.decrypt(
      _account(bob),
      chatId: FakeServer.chatId,
      messageId: message['messageId'] as String,
      senderId: alice,
      senderSignalDeviceId: 1,
      envelope: (message['envelope'] as Map).cast(),
      fetchHistory: () async => null,
    );
    expect(locked, isNull);
  });

  test('the chat asks for the history copy when an envelope fails', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    await alicePhone.bootstrap(_account(alice));
    await alicePhone.setUpHistory(_account(alice), aliceCode);
    await bobPhone.bootstrap(_account(bob));
    await bobPhone.setUpHistory(_account(bob), bobCode);
    const messageId = 'f2a3b4c5-d6e7-4f8a-9b0c-1d2e3f4a5b6c';
    await alicePhone.send(
      _account(alice),
      chatId: FakeServer.chatId,
      messageId: messageId,
      payload: {'text': 'Match at 4'},
    );
    final api = server.clientFor(bob);
    final chats = ChatWBeeChatRepository(
      api: api,
      e2ee: bobPhone,
      attachments: AttachmentRepository(api),
      account: () => _account(bob),
    );

    final first = await chats.fetchMessage(FakeServer.chatId, messageId);
    expect(first?.text, 'Match at 4');
    expect(server.historyFetches, 0);

    // The envelope is used up and the text lost: it comes from the
    // history copy, not "can't be shown".
    await bobPhone.forgetMessage(messageId);
    final again = await chats.fetchMessage(FakeServer.chatId, messageId);
    expect(again?.text, 'Match at 4');
    expect(again?.kind, MessageKind.text);
    expect(server.historyFetches, 1);
  });

  test('photos sent together say which album they are in', () async {
    final server = FakeServer();
    final alicePhone = _phone(server, alice);
    final bobPhone = _phone(server, bob);
    await alicePhone.bootstrap(_account(alice));
    await alicePhone.setUpHistory(_account(alice), aliceCode);
    await bobPhone.bootstrap(_account(bob));
    await bobPhone.setUpHistory(_account(bob), bobCode);
    ChatWBeeChatRepository chatsOf(String user, E2eeRepository phone) {
      final api = server.clientFor(user);
      return ChatWBeeChatRepository(
        api: api,
        e2ee: phone,
        attachments: AttachmentRepository(api),
        account: () => _account(user),
      );
    }

    const messageId = 'a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d';
    await chatsOf(alice, alicePhone).send(
      FakeServer.chatId,
      Message(
        id: messageId,
        text: 'Galle',
        time: DateTime.now(),
        isMe: true,
        albumId: 'album-1',
      ),
    );

    final received = await chatsOf(
      bob,
      bobPhone,
    ).fetchMessage(FakeServer.chatId, messageId);
    expect(received?.text, 'Galle');
    expect(received?.albumId, 'album-1');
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

  test('a new history key is sealed only to linked devices still signed '
      'in', () async {
    final server = FakeServer();
    final phone = _phone(server, alice);
    await phone.bootstrap(_account(alice));
    await phone.setUpHistory(_account(alice), aliceCode);
    for (final signalDeviceId in [2, 3]) {
      await phone.rememberLinkedDevice(
        _account(alice),
        signalDeviceId: signalDeviceId,
        linkPublicKey: (await X25519Keys.generate()).publicKey,
      );
    }

    // The tablet (3) logged out: still listed, but it gets nothing new.
    server.otherDevices[alice] = [
      {'deviceId': 'laptop', 'signalDeviceId': 2, 'role': 'linked'},
      {
        'deviceId': 'tablet',
        'signalDeviceId': 3,
        'role': 'linked',
        'signedOut': true,
        'signedOutAt': DateTime.now().toIso8601String(),
      },
    ];
    server.history[alice]!.rotationNeeded = true;

    expect(await phone.bootstrap(_account(alice)), isA<E2eeReady>());
    expect(server.history[alice]!.current, 2);
    final sealedTo = [
      for (final keyring in server.history[alice]!.keyrings)
        keyring['signalDeviceId'],
    ];
    expect(sealedTo, [2]);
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

  group("a contact's security code", () {
    late FakeServer server;
    late MemoryVault bobStore;
    late E2eeRepository bobPhone;
    late ChatWBeeChatRepository bobs;

    Future<E2eeRepository> setUpPhone(String user, String code) async {
      final phone = _phone(
        server,
        user,
        store: user == bob ? bobStore = MemoryVault() : null,
      );
      await phone.bootstrap(_account(user));
      await phone.setUpHistory(_account(user), code);
      return phone;
    }

    Future<void> send(E2eeRepository phone, Account account, String id) =>
        phone.send(
          account,
          chatId: FakeServer.chatId,
          messageId: id,
          payload: {'text': id},
        );

    Future<int> changes(E2eeRepository phone, String user) async =>
        (await phone.codeChanges().first)[user]?.length ?? 0;

    /// Alice's phone breaks: a new one has new keys, and signs her new
    /// history key.
    Future<E2eeRepository> replacePhone({required int signalDeviceId}) async {
      server.phones[alice] = signalDeviceId;
      server.keys.remove(alice);
      final phone = _phone(server, alice);
      final account = _account(alice, signalDeviceId: signalDeviceId);
      await phone.bootstrap(account);
      await phone.restore(account, aliceCode, becomePrimary: false);
      return phone;
    }

    setUp(() async {
      server = FakeServer();
      final alicePhone = await setUpPhone(alice, aliceCode);
      bobPhone = await setUpPhone(bob, bobCode);
      final api = server.clientFor(bob);
      bobs = ChatWBeeChatRepository(
        api: api,
        e2ee: bobPhone,
        attachments: AttachmentRepository(api),
        account: () => _account(bob),
      );
      await send(alicePhone, _account(alice), 'hello');
      expect(
        (await bobs.fetchMessage(FakeServer.chatId, 'hello'))?.text,
        'hello',
      );
      await send(bobPhone, _account(bob), 'hi');
      await send(alicePhone, _account(alice), 'how-are-you');
      await bobs.fetchMessage(FakeServer.chatId, 'how-are-you');
      await send(bobPhone, _account(bob), 'fine');
      expect(await changes(bobPhone, alice), 0);
    });

    test('is the same while they write from the same phone', () async {
      final before = server.deviceFetches;
      await bobPhone.checkSecurityCodes(_account(bob), FakeServer.chatId);
      expect(server.deviceFetches, before); // nothing to look at
      expect(await changes(bobPhone, alice), 0);
    });

    test('changes when they write from a new phone, once', () async {
      final told = <int>[];
      final listening = bobPhone.codeChanges().listen(
        (changes) => told.add(changes[alice]?.length ?? 0),
      );
      addTearDown(listening.cancel);
      final newPhone = await replacePhone(signalDeviceId: 2);
      final account = _account(alice, signalDeviceId: 2);
      await send(newPhone, account, 'new-phone');
      final read = await bobs.fetchMessage(FakeServer.chatId, 'new-phone');
      expect(read?.text, 'new-phone');

      // Looked at when the chat is opened, e.g. after a push read it.
      await bobPhone.checkSecurityCodes(_account(bob), FakeServer.chatId);
      expect(await changes(bobPhone, alice), 1);
      expect(told, [0, 1]);

      await send(bobPhone, _account(bob), 'nice');
      await send(newPhone, account, 'thanks');
      await bobs.fetchMessage(FakeServer.chatId, 'thanks');
      final fetches = server.deviceFetches;
      await bobPhone.checkSecurityCodes(_account(bob), FakeServer.chatId);
      expect(server.deviceFetches, fetches);
      expect(await changes(bobPhone, alice), 1);

      // Still known after the app was closed, but not after logging out.
      final reopened = _phone(server, bob, store: bobStore);
      expect(await changes(reopened, alice), 1);
      await reopened.wipe();
      expect(await changes(reopened, alice), 0);
      // Her own phone has nothing to say about her.
      expect(await newPhone.codeChanges().first, isEmpty);
    });

    test('changes when the same device has new keys, once', () async {
      final reset = await replacePhone(signalDeviceId: 1);
      await send(reset, _account(alice), 'reinstalled');
      final read = await bobs.fetchMessage(FakeServer.chatId, 'reinstalled');
      expect(read?.text, 'reinstalled');
      expect(await changes(bobPhone, alice), 1);
      await bobPhone.checkSecurityCodes(_account(bob), FakeServer.chatId);
      await send(bobPhone, _account(bob), 'ok');
      expect(await changes(bobPhone, alice), 1);
    });

    test('is checked when the user writes first', () async {
      await replacePhone(signalDeviceId: 2);
      bobPhone.forgetChatDevices();
      await send(bobPhone, _account(bob), 'are-you-there');
      expect(await changes(bobPhone, alice), 1);
    });

    test('is still to be checked after a check offline', () async {
      final newPhone = await replacePhone(signalDeviceId: 2);
      await send(newPhone, _account(alice, signalDeviceId: 2), 'new-phone');
      await bobs.fetchMessage(FakeServer.chatId, 'new-phone');
      final offline = E2eeRepository(
        api: ApiClient(
          baseUrl: 'https://test/api',
          httpClient: MockClient((_) => throw http.ClientException('offline')),
        ),
        sessionStorage: SessionStorage(),
        storeVault: bobStore,
        cacheVault: MemoryVault(),
      );
      await offline.checkSecurityCodes(_account(bob), FakeServer.chatId);
      expect(await changes(offline, alice), 0);
      final online = _phone(server, bob, store: bobStore);
      await online.checkSecurityCodes(_account(bob), FakeServer.chatId);
      expect(await changes(online, alice), 1);
    });
  });

  group('logging out and in again on the primary', () {
    test('needs no recovery code: the phone kept its keyring', () async {
      final server = FakeServer();
      final kept = MemoryVault();
      final phone = _phone(server, alice, kept: kept);
      final bobPhone = _phone(server, bob);
      await phone.bootstrap(_account(alice));
      await phone.setUpHistory(_account(alice), aliceCode);
      await bobPhone.bootstrap(_account(bob));
      await bobPhone.setUpHistory(_account(bob), bobCode);
      await phone.send(
        _account(alice),
        chatId: FakeServer.chatId,
        messageId: 'b0c1d2e3-f4a5-4b6c-8d7e-9f0a1b2c3d4e',
        payload: {'text': 'Before logging out'},
      );
      final authKey = server.history[alice]!.authKey;

      await phone.keepKeyringThroughLogout(_account(alice));
      _logOut(server, alice);
      await phone.wipe();
      expect(kept.data.keys, [alice]);

      // Logged in again: new Signal keys, and history carries on.
      expect(await phone.bootstrap(_account(alice)), isA<E2eeReady>());
      final history = server.history[alice]!;
      expect(history.current, 2);
      expect(history.authKey, authKey); // the recovery code still works
      expect(history.keyrings, isEmpty);
      expect(kept.data, isEmpty);

      // The new key is signed with the new identity key.
      final identity = IdentityKey.fromBytes(
        base64Decode(server.keys[alice]!['identityKey'] as String),
        0,
      );
      final newKey = history.keys.last;
      expect(
        Curve.verifySignature(
          identity.publicKey,
          historyKeySignatureMessage(
            alice,
            2,
            base64Decode(newKey['publicKey'] as String),
          ),
          base64Decode(newKey['signature'] as String),
        ),
        isTrue,
      );

      // Old messages read from their history copies.
      expect(await _read(phone, server, 0, alice, envelope: false), {
        'text': 'Before logging out',
      });

      // The recovery code still opens the backup, with both versions.
      final newPhone = _phone(server, alice);
      expect(
        await newPhone.bootstrap(_account(alice)),
        isA<E2eeNeedsRecoveryCode>(),
      );
      await newPhone.restore(_account(alice), aliceCode, becomePrimary: false);
      expect(await _read(newPhone, server, 0, alice, envelope: false), {
        'text': 'Before logging out',
      });
    });

    test(
      'a kept keyring that is out of date needs the recovery code',
      () async {
        final server = FakeServer();
        final kept = MemoryVault();
        final phone = _phone(server, alice, kept: kept);
        await phone.bootstrap(_account(alice));
        await phone.setUpHistory(_account(alice), aliceCode);

        await phone.keepKeyringThroughLogout(_account(alice));
        _logOut(server, alice);
        await phone.wipe();
        // E.g. another phone restored the account in the meantime.
        server.history[alice]!.backupChanged();

        expect(
          await phone.bootstrap(_account(alice)),
          isA<E2eeNeedsRecoveryCode>(),
        );
        expect(kept.data, isEmpty);
        expect(server.history[alice]!.current, isNull);
      },
    );

    test(
      'a linked device keeps nothing; "erase this phone" forgets all',
      () async {
        final server = FakeServer();
        final kept = MemoryVault();
        final phone = _phone(server, alice, kept: kept);
        await phone.bootstrap(_account(alice));
        await phone.setUpHistory(_account(alice), aliceCode);

        await phone.keepKeyringThroughLogout(_account(alice));
        expect(kept.data.keys, [alice]);
        await phone.keepKeyringThroughLogout(
          _account(alice, role: DeviceRole.linked),
        );
        expect(kept.data, isEmpty);

        await phone.keepKeyringThroughLogout(_account(alice));
        await phone.forgetKeptKeyrings(userId: bob);
        expect(kept.data.keys, [alice]);
        await phone.forgetKeptKeyrings();
        expect(kept.data, isEmpty);
      },
    );
  });
}
