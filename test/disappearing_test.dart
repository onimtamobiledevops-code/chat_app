import 'dart:async';
import 'dart:convert';

import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/notifications/delivered_notifications.dart';
import 'package:chat_app/core/notifications/message_notifications.dart';
import 'package:chat_app/core/notifications/push_notification_service.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:chat_app/features/chats/providers/disappearing_provider.dart';
import 'package:chat_app/features/push/message_push.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show IOSFlutterLocalNotificationsPlugin;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_realtime.dart';

const _me = '+94771234567';

final _account = Account(
  user: const User(id: _me, name: 'Me'),
  status: AccountStatus.approved,
  device: const DeviceStatus(
    signalDeviceId: 1,
    role: DeviceRole.primary,
    pinStatus: PinStatus.unlocked,
  ),
);

/// The API, answering [handle], and the requests it got.
ChatWBeeChatRepository _repository(
  Map<String, Object?> Function(http.Request request) handle,
  List<http.Request> asked,
) {
  final api = ApiClient(
    httpClient: MockClient((request) async {
      asked.add(request);
      return http.Response(
        jsonEncode({'success': true, ...handle(request)}),
        200,
      );
    }),
  )..token = 'session';
  return ChatWBeeChatRepository(
    api: api,
    e2ee: E2eeRepository(
      api: api,
      sessionStorage: SessionStorage(),
      storeVault: MemoryVault(),
      cacheVault: MemoryVault(),
    ),
    attachments: AttachmentRepository(api),
    account: () => _account,
  );
}

/// What a phone remembers, with when each message disappears.
class _Remembered extends E2eeRepository {
  _Remembered()
    : super(
        api: ApiClient(),
        sessionStorage: SessionStorage(),
        storeVault: MemoryVault(),
        cacheVault: MemoryVault(),
      );

  final _messages = <String, ({String chatId, DateTime at})>{};
  final _noted = StreamController<DateTime>.broadcast();

  void remember(String messageId, String chatId, DateTime at) {
    _messages[messageId] = (chatId: chatId, at: at);
    _noted.add(at);
  }

  @override
  Stream<DateTime> get expiriesNoted => _noted.stream;

  @override
  Future<List<({String messageId, String? chatId})>> forgetExpired() async {
    final now = clock.now();
    final gone = [
      for (final MapEntry(:key, :value) in _messages.entries)
        if (!value.at.isAfter(now)) (messageId: key, chatId: value.chatId),
    ];
    for (final message in gone) {
      _messages.remove(message.messageId);
    }
    return gone;
  }

  @override
  Future<DateTime?> nextExpiry() async {
    DateTime? next;
    for (final message in _messages.values) {
      if (next == null || message.at.isBefore(next)) next = message.at;
    }
    return next;
  }
}

/// The notifications iOS showed itself.
class _Shown extends DeliveredNotifications {
  _Shown(this.notices);

  final List<DeliveredNotice> notices;
  final removed = <String>[];

  @override
  Future<List<DeliveredNotice>> list() async => [...notices];

  @override
  Future<void> remove(Iterable<String> ids) async {
    final gone = ids.toSet();
    removed.addAll(gone);
    notices.removeWhere((notice) => gone.contains(notice.id));
  }
}

class _Files extends AttachmentRepository {
  _Files() : super(ApiClient());

  final forgotten = <String>[];

  @override
  Future<void> forget(String messageId) async => forgotten.add(messageId);
}

void main() {
  test('the timers the app offers, as the API names them', () {
    expect(
      [for (final timer in Disappearing.values) timer.id],
      ['off', '24h', '7d', '90d'],
    );
    expect(
      [for (final timer in Disappearing.values) timer.label],
      ['Off', '24 hours', '7 days', '90 days'],
    );
    expect(Disappearing.ofSeconds(0), Disappearing.off);
    expect(Disappearing.ofSeconds(86400), Disappearing.day);
    expect(Disappearing.ofSeconds(604800), Disappearing.week);
    expect(Disappearing.ofSeconds(7776000), Disappearing.ninetyDays);
    // One the app doesn't offer is still on.
    expect(Disappearing.ofSeconds(3600), Disappearing.day);
    expect(
      const Chat(
        id: 'a',
        user: User(id: 'a', name: 'A'),
        disappearingSeconds: 604800,
      ).isDisappearing,
      isTrue,
    );
    expect(
      const Chat(
        id: 'a',
        user: User(id: 'a', name: 'A'),
      ).isDisappearing,
      isFalse,
    );
  });

  test('a message has expired once its time comes, not before', () {
    final at = DateTime(2026, 12, 29, 9);
    final message = Message(
      id: 'm',
      text: 'Hi',
      time: at.subtract(const Duration(days: 1)),
      isMe: false,
      expiresAt: at,
    );
    withClock(Clock.fixed(at.subtract(const Duration(seconds: 1))), () {
      expect(message.hasExpired, isFalse);
    });
    withClock(Clock.fixed(at), () => expect(message.hasExpired, isTrue));
    expect(message.copyWith(text: 'Hey').expiresAt, at);
    expect(message.copyWith(dropExpiry: true).expiresAt, isNull);
    expect(
      Message(id: 'n', text: 'Stays', time: at, isMe: true).hasExpired,
      isFalse,
    );
  });

  test("each chat's timer and each message's time come from the server; "
      'the timer is sent as the API names it', () async {
    final asked = <http.Request>[];
    final expiresAt = DateTime.utc(2026, 12, 30, 9);
    final chats = _repository((request) {
      if (request.url.path.endsWith('/disappearing')) {
        final duration = (jsonDecode(request.body) as Map)['duration'];
        // The server says the chat's timer, or only that it worked.
        return duration == '7d'
            ? {
                'chat': {'disappearingSeconds': 604800},
              }
            : const {};
      }
      return {
        'chats': [
          {
            'chatId': 'a',
            'isGroup': false,
            'disappearingSeconds': 86400,
            'participants': [
              {'userId': '+94770000001', 'name': 'Amali'},
            ],
            'lastMessage': {
              'id': 'm1',
              'senderId': '+94770000001',
              'isSystem': true,
              'systemEvent': 'disappearing_changed',
              'text': 'Amali turned on disappearing messages.',
              'timestamp': '2026-12-29T09:00:00Z',
              'expiresAt': expiresAt.toIso8601String(),
            },
          },
          {
            'chatId': 'b',
            'isGroup': false,
            'participants': [
              {'userId': '+94770000002', 'name': 'Kasun'},
            ],
          },
        ],
      };
    }, asked);

    final [timed, plain] = await chats.fetchChats();
    expect(timed.disappearingSeconds, 86400);
    expect(timed.disappearing, Disappearing.day);
    expect(timed.lastMessage?.expiresAt?.isAtSameMomentAs(expiresAt), isTrue);
    expect(timed.lastMessage?.systemEvent, 'disappearing_changed');
    expect(plain.isDisappearing, isFalse);

    expect(await chats.setDisappearing('a', Disappearing.week), 604800);
    expect(await chats.setDisappearing('a', Disappearing.ninetyDays), 7776000);
    expect(await chats.setDisappearing('a', Disappearing.off), 0);
    final posts = [
      for (final request in asked)
        if (request.method == 'POST') request,
    ];
    expect([
      for (final post in posts) post.url.path,
    ], everyElement('/api/chats/a/disappearing'));
    expect(
      [for (final post in posts) jsonDecode(post.body)],
      [
        {'duration': '7d'},
        {'duration': '90d'},
        {'duration': 'off'},
      ],
    );
  });

  test("a push's message disappears as the push says, else after its "
      "chat's timer", () {
    final sent = DateTime.fromMillisecondsSinceEpoch(1767000000000);
    MessagePush? push(Map<String, String> extra) => MessagePush.from(
      PushEvent.fromData({
        'msg_type': '11',
        'Details': jsonEncode({
          'action': 'new_message',
          'chatId': 'a',
          'messageId': 'm',
          'senderId': '+94770000001',
          'timestamp': '${sent.millisecondsSinceEpoch}',
          ...extra,
        }),
      }),
    );
    expect(push(const {})!.expiresAfter(0), isNull);
    expect(
      push(const {})!.expiresAfter(86400),
      sent.add(const Duration(days: 1)),
    );
    expect(
      push(const {
        'expiresAt': '2026-12-31T00:00:00Z',
      })!.expiresAfter(86400)?.isAtSameMomentAs(DateTime.utc(2026, 12, 31)),
      isTrue,
    );
  });

  testWidgets('the phone forgets each message as its time comes: its file '
      "and its chat's notification too; a sooner one wakes it sooner", (
    tester,
  ) async {
    final remembered = _Remembered();
    final files = _Files();
    final notifications = FakeMessageNotifications();
    final start = clock.now();
    remembered
      ..remember('a1', 'chat-a', start.add(const Duration(minutes: 1)))
      ..remember('b1', 'chat-b', start.add(const Duration(minutes: 10)))
      // Gone already, while the app was closed.
      ..remember('old', 'chat-a', start.subtract(const Duration(hours: 1)));
    final sweeper = DisappearingSweeper(
      e2ee: remembered,
      attachments: files,
      notifications: notifications,
    );
    addTearDown(sweeper.dispose);
    await sweeper.sweep();
    expect(files.forgotten, ['old']);
    expect(notifications.forgotten, ['chat-a old']);

    remembered.remember('c1', 'chat-c', start.add(const Duration(seconds: 30)));
    await tester.pump(const Duration(seconds: 30));
    expect(files.forgotten, ['old', 'c1']);
    expect(notifications.forgotten.last, 'chat-c c1');

    await tester.pump(const Duration(seconds: 30));
    expect(files.forgotten, ['old', 'c1', 'a1']);
    await tester.pump(const Duration(minutes: 8));
    expect(files.forgotten, hasLength(3));
    await tester.pump(const Duration(minutes: 1));
    expect(files.forgotten, ['old', 'c1', 'a1', 'b1']);
    expect(notifications.forgotten, [
      'chat-a old',
      'chat-c c1',
      'chat-a a1',
      'chat-b b1',
    ]);
  });

  group('iOS: the notifications the phone showed itself', () {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('chatwbee/delivered_notifications');
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    late List<MethodCall> calls;
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      IOSFlutterLocalNotificationsPlugin.registerWith();
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        plugin,
        (call) async => call.method == 'initialize' ? true : null,
      );
      calls = [];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return call.method == 'list'
            ? [
                {
                  'id': 'n1',
                  'action': 'new_message',
                  'chatId': 'a',
                  'messageId': 'm1',
                  'sentAt': 1767000000000.0,
                  'expiresAt': '2026-12-31T00:00:00Z',
                },
                {
                  'id': 'n2',
                  'action': 'group_announcement',
                  'chatId': 'g',
                  'messageId': null,
                  'sentAt': 1767000000000,
                  'expiresAt': null,
                },
                {'id': 'broken'},
              ]
            : null;
      });
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      binding.defaultBinaryMessenger.setMockMethodCallHandler(plugin, null);
    });

    test('are read from AppDelegate, and removed by id', () async {
      const delivered = DeliveredNotifications();
      final [message, alert] = await delivered.list();
      expect(message.id, 'n1');
      expect(message.isMessage, isTrue);
      expect(message.chatId, 'a');
      expect(message.messageId, 'm1');
      expect(
        message.sentAt,
        DateTime.fromMillisecondsSinceEpoch(1767000000000),
      );
      expect(
        message.expiresAt?.isAtSameMomentAs(DateTime.utc(2026, 12, 31)),
        isTrue,
      );
      expect(alert.isMessage, isFalse);
      expect(alert.messageId, isNull);
      expect(alert.expiresAt, isNull);

      await delivered.remove(['n1']);
      await delivered.remove(const []);
      expect(calls.last.method, 'remove');
      expect(calls.last.arguments, ['n1']);
      expect(calls.where((c) => c.method == 'remove'), hasLength(1));

      // Android has none: the app shows every one itself.
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      calls.clear();
      expect(await delivered.list(), isEmpty);
      await delivered.remove(['n1']);
      expect(calls, isEmpty);
    });

    DeliveredNotice notice(
      String id,
      String chatId, {
      String messageId = 'm',
      String action = 'new_message',
      required DateTime sentAt,
      DateTime? expiresAt,
    }) => DeliveredNotice(
      id: id,
      action: action,
      chatId: chatId,
      messageId: messageId,
      sentAt: sentAt,
      expiresAt: expiresAt,
    );

    test("opening a chat takes away its own; a message that disappeared "
        'takes away only its own', () async {
      final now = DateTime.now();
      final shown = _Shown([
        notice('n1', 'a', messageId: 'm1', sentAt: now),
        notice('n2', 'a', messageId: 'm2', sentAt: now),
        notice('n3', 'a', action: 'group_announcement', sentAt: now),
        notice('n4', 'b', messageId: 'm4', sentAt: now),
      ]);
      final notifications = MessageNotifications(null, shown);
      await notifications.forget('a', ['m1']);
      expect(shown.removed, ['n1']);
      await notifications.cancel('a', announcements: false);
      expect(shown.removed, ['n1', 'n2']);
      await notifications.cancel('a');
      expect(shown.removed, ['n1', 'n2', 'n3']);
      expect([for (final n in shown.notices) n.id], ['n4']);
    });

    testWidgets('one goes when the push said, else as long after it was sent '
        "as its chat's timer, and the app wakes for the next", (tester) async {
      // A widget test may not end with it changed; this needs no channel.
      debugDefaultTargetPlatformOverride = null;
      final now = clock.now();
      final shown = _Shown([
        // Sent 25 hours ago, in a chat of 24 hours: gone already.
        notice('late', 'a', sentAt: now.subtract(const Duration(hours: 25))),
        // Sent 23 hours ago: in an hour.
        notice('soon', 'a', sentAt: now.subtract(const Duration(hours: 23))),
        // The push said: in ten minutes.
        notice(
          'said',
          'c',
          sentAt: now,
          expiresAt: now.add(const Duration(minutes: 10)),
        ),
        // A chat without a timer, and an alert: they stay.
        notice('stays', 'b', sentAt: now.subtract(const Duration(days: 9))),
        notice(
          'alert',
          'a',
          action: 'group_announcement',
          sentAt: now.subtract(const Duration(days: 9)),
        ),
      ]);
      final sweeper = DisappearingSweeper(
        e2ee: _Remembered(),
        attachments: _Files(),
        notifications: FakeMessageNotifications(),
        delivered: shown,
        timerOf: (chatId) => chatId == 'a' ? 86400 : 0,
      );
      addTearDown(sweeper.dispose);
      await sweeper.sweep();
      expect(shown.removed, ['late']);
      await tester.pump(const Duration(minutes: 10));
      expect(shown.removed, ['late', 'said']);
      await tester.pump(const Duration(minutes: 49));
      expect(shown.removed, hasLength(2));
      await tester.pump(const Duration(minutes: 1));
      expect(shown.removed, ['late', 'said', 'soon']);
      expect([for (final n in shown.notices) n.id], ['stays', 'alert']);
    });
  });
}
