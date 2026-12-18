import 'dart:async';
import 'dart:convert';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/auth_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('the API says after each request whether the server answered', () {
    Future<List<bool>> said(
      Future<http.Response> Function(http.Request) answer,
    ) async {
      final api = ApiClient(httpClient: MockClient(answer));
      final said = <bool>[];
      final listening = api.reached.listen(said.add);
      try {
        await api.get('/chats');
      } on ApiException {
        // What's said is what matters here.
      }
      await pumpEventQueue();
      await listening.cancel();
      return said;
    }

    test('an answer, even an error, is an answer', () async {
      expect(
        await said(
          (_) async => http.Response(jsonEncode({'success': true}), 200),
        ),
        [true],
      );
      expect(
        await said(
          (_) async => http.Response(jsonEncode({'success': false}), 500),
        ),
        [true],
      );
      expect(
        await said(
          (_) async => http.Response(jsonEncode({'success': false}), 404),
        ),
        [true],
      );
    });

    test('no network is no answer', () async {
      expect(await said((_) => throw http.ClientException('No route')), [
        false,
      ]);
    });

    testWidgets('nothing in time is no answer', (tester) async {
      final api = ApiClient(
        httpClient: MockClient((_) => Completer<http.Response>().future),
      );
      final said = <bool>[];
      final listening = api.reached.listen(said.add);
      Object? failed;
      unawaited(
        api.get('/chats').then<void>((_) {}, onError: (Object e) => failed = e),
      );
      await tester.pump(const Duration(seconds: 29));
      expect(said, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      expect(said, [false]);
      expect((failed! as ApiException).isNetworkError, isTrue);
      unawaited(listening.cancel());
    });
  });

  group("the app can't start", () {
    final saved = Account(
      user: const User(id: '+94771234567', name: 'Kasun'),
      status: AccountStatus.approved,
      device: const DeviceStatus(),
    );
    const noAnswer = ApiException("Can't reach ChatWBee.");
    const trouble = ApiException('Down', statusCode: 503);
    const restricted = ApiException('Pending', statusCode: 403);

    test('without an answer and no saved account', () {
      expect(cantStart(noAnswer, saved: null), isTrue);
      expect(cantStart(trouble, saved: null), isTrue);
    });

    test('but it can with a saved account, or with an answer', () {
      expect(cantStart(noAnswer, saved: saved), isFalse);
      expect(cantStart(trouble, saved: saved), isFalse);
      expect(cantStart(restricted, saved: null), isFalse);
    });

    test('so starting fails without a saved account to start with', () async {
      Future<Account?> start(Account? account) => ChatWBeeAuthRepository(
        api: ApiClient(
          httpClient: MockClient((_) => throw http.ClientException('No route')),
        ),
        storage: _Stored(
          StoredSession(token: 'device-token', account: account),
        ),
        firebaseAuth: _NoFirebase(),
      ).restoreSession();

      await expectLater(
        start(null),
        throwsA(isA<ApiException>().having((e) => e.isNetworkError, '', true)),
      );
      expect(await start(saved), same(saved));
    });
  });
}

/// A session saved on this device.
class _Stored extends SessionStorage {
  _Stored(this.session);

  final StoredSession session;

  @override
  Future<void> forgetPreviousInstall() async {}

  @override
  Future<StoredSession?> readSession() async => session;
}

class _NoFirebase extends Fake implements fb.FirebaseAuth {}
