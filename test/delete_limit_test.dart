import 'dart:convert';
import 'dart:io';

import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/utils/format.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:chat_app/features/conversation/providers/conversation_provider.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The delete-for-everyone time limit (MOBILE_INTEGRATION §8).
void main() {
  test('the limit comes with the messages; none unless the server says '
      'so', () async {
    var answer = <String, Object?>{};
    final api = ApiClient(
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({'success': true, 'messages': const [], ...answer}),
          200,
        ),
      ),
    )..token = 'session';
    final repository = ChatWBeeChatRepository(
      api: api,
      e2ee: E2eeRepository(
        api: api,
        sessionStorage: SessionStorage(),
        cacheVault: MemoryVault(),
      ),
      attachments: AttachmentRepository(api, root: () async => Directory('x')),
      account: () => Account(
        user: const User(id: '+94771234567', name: 'Me'),
        status: AccountStatus.approved,
        device: const DeviceStatus(
          signalDeviceId: 1,
          role: DeviceRole.primary,
          pinStatus: PinStatus.unlocked,
        ),
      ),
    );
    Future<int> limit() async =>
        (await repository.fetchMessages('c1')).deleteForEveryoneMinutes;
    expect(await limit(), 0);
    answer = {'deleteForEveryoneMinutes': 60};
    expect(await limit(), 60);
    answer = {'deleteForEveryoneMinutes': 0};
    expect(await limit(), 0);
  });

  test('a message is too old once the limit has passed', () {
    final sent = DateTime(2026, 12, 15, 10);
    final message = Message(id: 'm1', text: 'Hi', time: sent, isMe: true);
    bool tooLate(int limit, Duration after) => withClock(
      Clock.fixed(sent.add(after)),
      () => ConversationState(
        deleteForEveryoneMinutes: limit,
      ).tooLateToDelete(message),
    );
    expect(tooLate(60, const Duration(minutes: 59, seconds: 59)), isFalse);
    expect(tooLate(60, const Duration(minutes: 60)), isTrue);
    expect(tooLate(0, const Duration(days: 400)), isFalse); // no limit
    // The phone's clock is behind the server's.
    expect(tooLate(60, const Duration(minutes: -5)), isFalse);
  });

  test('limits are written in the largest unit that fits', () {
    expect(
      [
        for (final minutes in [1, 15, 60, 90, 120, 1440, 2880, 1500])
          formatMinutes(minutes),
      ],
      [
        '1 minute',
        '15 minutes',
        '1 hour',
        '90 minutes',
        '2 hours',
        '1 day',
        '2 days',
        '25 hours',
      ],
    );
  });
}
