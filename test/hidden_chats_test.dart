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
  late List<http.Request> asked;
  late Map<String, Object?> answer;
  late ChatWBeeChatRepository repository;

  setUp(() {
    asked = [];
    answer = {};
    final api = ApiClient(
      httpClient: MockClient((request) async {
        asked.add(request);
        return http.Response(jsonEncode({'success': true, ...answer}), 200);
      }),
    )..token = 'session';
    repository = ChatWBeeChatRepository(
      api: api,
      e2ee: E2eeRepository(
        api: api,
        sessionStorage: SessionStorage(),
        cacheVault: MemoryVault(),
      ),
      attachments: AttachmentRepository(api, root: () async => Directory('x')),
      account: () => _account,
    );
  });

  test('hidden chats come from their own list, shaped like the chat '
      'list', () async {
    answer = {
      'chats': [
        {
          'chatId': 'c1',
          'isGroup': false,
          'unreadCount': 1,
          'participants': [
            {'userId': '+94771234567', 'name': 'Me'},
            {'userId': '+94770000001', 'name': 'Nimal'},
          ],
        },
        {'chatId': 'g1', 'isGroup': true, 'groupName': 'Team'},
      ],
    };
    final hidden = await repository.fetchHiddenChats();
    expect(asked.single.method, 'GET');
    expect(asked.single.url.path, '/api/chats/hidden');
    expect([for (final c in hidden) c.user.name], ['Nimal', 'Team']);
    expect([for (final c in hidden) c.isGroup], [false, true]);
    expect(hidden.first.unreadCount, 1);
  });

  test('a chat is hidden and unhidden on the server', () async {
    await repository.hide('c1');
    await repository.unhide('c1');
    expect(
      [for (final r in asked) '${r.method} ${r.url.path}'],
      ['POST /api/chats/c1/hide', 'POST /api/chats/c1/unhide'],
    );
  });
}
