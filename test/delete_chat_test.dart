import 'dart:convert';
import 'dart:io';

import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _account = Account(
  user: const User(id: '+94771234567', name: 'Me'),
  status: AccountStatus.approved,
  device: const DeviceStatus(
    signalDeviceId: 1,
    role: DeviceRole.primary,
    pinStatus: PinStatus.unlocked,
  ),
);

void main() {
  late Directory files;
  late MemoryVault cache;
  late List<http.Request> asked;
  late ChatWBeeChatRepository repository;
  late Map<String, Object?> chatsBody;

  setUp(() async {
    files = await Directory.systemTemp.createTemp('attachments');
    cache = MemoryVault()
      ..data = {
        // What this phone decrypted, each with its chat.
        'm1': {'text': 'Hi', r'$chat': 'c1'},
        'm2': {'text': 'Other chat', r'$chat': 'c2'},
        // Kept before payloads said their chat.
        'm3': {'text': 'Old'},
      };
    for (final id in ['m1', 'm2', 'm3']) {
      await File('${files.path}/$id/photo.jpg').create(recursive: true);
    }
    asked = [];
    chatsBody = {};
    final api = ApiClient(
      httpClient: MockClient((request) async {
        asked.add(request);
        return http.Response(jsonEncode({'success': true, ...chatsBody}), 200);
      }),
    )..token = 'session';
    repository = ChatWBeeChatRepository(
      api: api,
      e2ee: E2eeRepository(
        api: api,
        sessionStorage: SessionStorage(),
        cacheVault: cache,
      ),
      attachments: AttachmentRepository(api, root: () async => files),
      account: () => _account,
    );
  });

  tearDown(() => files.delete(recursive: true));

  test("deleting a chat clears it on the server, and this phone's copy of "
      'its messages and files', () async {
    await repository.deleteChat('c1', messageIds: ['m3']);
    expect(asked.single.method, 'POST');
    expect(asked.single.url.path, '/api/chats/c1/delete');

    await Future<void>.delayed(const Duration(milliseconds: 400)); // saved
    expect(cache.data.keys, ['m2']); // another chat's stays
    expect(await Directory('${files.path}/m1').exists(), isFalse);
    expect(await Directory('${files.path}/m3').exists(), isFalse);
    expect(await Directory('${files.path}/m2').exists(), isTrue);
  });

  test('only one-to-one chats and the ChatWBee chat can be deleted', () async {
    chatsBody = {
      'chats': [
        {'chatId': 'c1', 'isGroup': false, 'participants': const []},
        {
          'chatId': 'g1',
          'isGroup': true,
          'groupName': 'ChatWBee',
          'createdBy': 'system',
          'adminOnlyMessaging': true,
        },
        {'chatId': 'g2', 'isGroup': true, 'groupName': 'Team'},
      ],
    };
    final chats = await repository.fetchChats();
    expect([for (final c in chats) c.canDelete], [true, true, false]);
    expect([for (final c in chats) c.isSystem], [false, true, false]);
  });
}
