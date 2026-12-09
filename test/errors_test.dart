import 'dart:convert';

import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// MOBILE_INTEGRATION §15: what each kind of error tells people.
void main() {
  ApiClient api(int status, Map<String, Object?> body) => ApiClient(
    httpClient: MockClient(
      (_) async => http.Response(jsonEncode(body), status),
    ),
  );

  Future<ApiException> failure(ApiClient client) async {
    try {
      await client.get('/anything');
    } on ApiException catch (e) {
      return e;
    }
    fail('It should have failed');
  }

  test("a bad request says the server's reason", () async {
    final e = await failure(
      api(400, {'success': false, 'error': 'Name is required'}),
    );
    expect(e.message, 'Name is required');
    expect(e.statusCode, 400);
  });

  test("the server's own trouble says to try again later", () async {
    for (final status in [500, 502, 503]) {
      final e = await failure(
        api(status, {'success': false, 'error': 'ECONNREFUSED 127.0.0.1'}),
      );
      expect(e.message, serverTroubleMessage);
      expect(e.statusCode, status);
      // The server's words are still there, e.g. for the log.
      expect(e.body['error'], 'ECONNREFUSED 127.0.0.1');
    }
  });

  test("a number that isn't on ChatWBee says so", () async {
    final client = api(404, {'success': false, 'error': 'User not found'});
    final chats = ChatWBeeChatRepository(
      api: client,
      e2ee: E2eeRepository(
        api: client,
        sessionStorage: SessionStorage(),
        storeVault: MemoryVault(),
        cacheVault: MemoryVault(),
      ),
      attachments: AttachmentRepository(client),
      account: () => null,
    );
    await expectLater(
      chats.openChat('+94770000009'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          "This number isn't on ChatWBee.",
        ),
      ),
    );
  });
}
