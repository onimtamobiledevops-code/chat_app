import 'dart:convert';
import 'dart:io';

import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/theme/app_theme.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:chat_app/features/conversation/widgets/message_actions.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:chat_app/features/conversation/widgets/message_search.dart';
import 'package:chat_app/features/links/link_previews.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// System messages and the ChatWBee chat (MOBILE_INTEGRATION §7–§8).
void main() {
  late Map<String, Object?> answer;
  late ChatWBeeChatRepository repository;

  setUp(() {
    final api = ApiClient(
      httpClient: MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(jsonEncode({'success': true, ...answer})),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    )..token = 'session';
    repository = ChatWBeeChatRepository(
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
  });

  Map<String, Object?> system(
    String id,
    String? event,
    String? text, {
    bool isDeleted = false,
  }) => {
    'messageId': id,
    'cursor': 1,
    'senderId': 'system',
    'senderName': 'ChatWBee',
    'type': 'text',
    'timestamp': '2026-12-15T10:12:00Z',
    'envelope': null,
    'history': null,
    'text': text,
    'isSystem': true,
    'systemEvent': event,
    'isDeleted': isDeleted,
  };

  test('system messages say what they are about', () async {
    answer = {
      'messages': [
        system('m1', 'call_missed', '📞 Missed voice call'),
        system('m2', 'announcement', '📢 Closed on *Friday*'),
        system('m3', 'welcome', 'Welcome!'),
        system('m4', 'admin_message', 'Hello'),
        system('m5', null, 'Kasun added Nimal'),
        system(
          'm6',
          'announcement',
          '⊘ This message was deleted',
          isDeleted: true,
        ),
      ],
    };
    final messages = (await repository.fetchMessages('g1')).messages;
    List<String> ids(bool Function(Message) test) => [
      for (final m in messages)
        if (test(m)) m.id,
    ];
    expect(ids((m) => m.isCallLine), ['m1']);
    expect(ids((m) => m.isAnnouncement), ['m2']);
    expect(ids((m) => m.isFromTeam), ['m2', 'm3', 'm4']);
    expect(ids((m) => m.kind == MessageKind.deleted), ['m6']);

    // The card has an icon instead of the emoji; the list keeps it.
    expect(messages[1].shownText, 'Closed on *Friday*');
    expect(messages[1].preview, '📢 Closed on Friday');

    // The team's messages can be copied, starred, pinned and found, and no
    // more than that.
    for (final message in messages) {
      expect(
        actionsFor(message),
        message.isFromTeam
            ? [MessageAction.copy, MessageAction.star, MessageAction.pin]
            : isEmpty,
      );
      expect(canReactTo(message), isFalse);
    }
    expect(actionsFor(messages[1], starred: true, pinned: true), [
      MessageAction.copy,
      MessageAction.unstar,
      MessageAction.unpin,
    ]);
    expect(searchMessages(messages, 'friday'), ['m2']);
    expect(searchMessages(messages, 'nimal'), isEmpty);
  });

  test("the ChatWBee chat has the app's logo, and only its team writes "
      'there', () async {
    answer = {
      'chats': [
        {
          'chatId': 'g1',
          'isGroup': true,
          'groupName': 'ChatWBee',
          'groupAvatarUrl': null,
          'createdBy': 'system',
          'adminOnlyMessaging': true,
          // Whatever the role.
          'role': 'admin',
          // As the list has it: no `text`.
          'lastMessage': {
            'id': 'm1',
            'type': 'text',
            'senderId': 'system',
            'preview': 'Welcome!',
            'envelope': null,
            'isSystem': true,
          },
        },
        {
          'chatId': 'g2',
          'isGroup': true,
          'groupName': 'ChatWBee',
          'createdBy': '+94770000001',
          'role': 'member',
        },
      ],
    };
    final [bee, group] = await repository.fetchChats();
    expect(bee.user.photoAsset, chatWBeeLogo);
    expect(bee.canSend, isFalse);
    expect(bee.lastMessage!.preview, 'Welcome!');
    // A group someone named so isn't it.
    expect(group.user.photoAsset, isNull);
    expect(group.isSystem, isFalse);
    expect(group.canSend, isTrue);
  });

  group('on screen', () {
    Future<void> show(
      WidgetTester tester,
      Message message, {
      String? search,
      ValueChanged<Rect>? onLongPress,
      ValueChanged<Uri>? onOpenLink,
      LinkPreviews? previews,
    }) => tester.pumpWidget(
      ProviderScope(
        overrides: [
          linkPreviewsProvider.overrideWithValue(
            previews ??
                LinkPreviews(
                  api: ApiClient(
                    httpClient: MockClient((_) async => http.Response('', 503)),
                  ),
                ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: MessageBubble(
              message: message,
              searchQuery: search,
              onLongPress: onLongPress,
              onOpenLink: onOpenLink,
            ),
          ),
        ),
      ),
    );

    Message message(String text, String? event, {bool isEdited = false}) =>
        Message(
          id: 'm1',
          text: text,
          time: DateTime(2026, 12, 15, 15, 42),
          isMe: false,
          kind: MessageKind.system,
          systemEvent: event,
          isEdited: isEdited,
        );

    testWidgets("a call's line has its time, other lines don't", (
      tester,
    ) async {
      await show(tester, message('📞 Missed voice call', 'call_missed'));
      expect(find.text('📞 Missed voice call · 3:42 PM'), findsOneWidget);
      await show(tester, message('Kasun added Nimal', 'member_added'));
      expect(find.text('Kasun added Nimal'), findsOneWidget);
    });

    testWidgets('an announcement is a card', (tester) async {
      Rect? pressed;
      Uri? opened;
      await show(
        tester,
        message('📢 Closed on *Friday*', 'announcement', isEdited: true),
        onLongPress: (anchor) => pressed = anchor,
      );
      final card = find.byKey(const ValueKey('announcement'));
      expect(card, findsOneWidget);
      expect(find.byIcon(Icons.campaign_rounded), findsOneWidget);
      expect(find.text('Announcement'), findsOneWidget);
      expect(find.text('From ChatWBee'), findsOneWidget);
      expect(find.textContaining('📢', findRichText: true), findsNothing);
      expect(find.text('Closed on Friday', findRichText: true), findsOneWidget);
      expect(find.text('edited · '), findsOneWidget);
      expect(find.text('3:42 PM'), findsOneWidget);
      await tester.longPress(card);
      expect(pressed, tester.getRect(card));

      await show(
        tester,
        message('📢 https://example.com/news', 'announcement'),
        onOpenLink: (url) => opened = url,
      );
      await tester.tap(
        find.text('https://example.com/news', findRichText: true),
      );
      expect(opened, Uri.parse('https://example.com/news'));
    });

    testWidgets("links in the team's messages get a preview from the server, "
        'other system messages none', (tester) async {
      final asked = <String>[];
      final previews = LinkPreviews(
        api: ApiClient(
          httpClient: MockClient((request) async {
            asked.add(request.url.queryParameters['url']!);
            return http.Response(
              jsonEncode({
                'success': true,
                'preview': {
                  'url': 'https://example.com/elsewhere',
                  'title': 'Opening hours',
                  'description': 'Open all week',
                  'icon':
                      'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB'
                      'CAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5E'
                      'rkJggg==',
                },
              }),
              200,
            );
          }),
        )..token = 'session',
      );
      const text = 'See https://example.com/hours today';
      final card = find.byKey(const ValueKey('link-card'));
      for (final event in ['announcement', 'welcome', 'admin_message']) {
        final opened = <Uri>[];
        await show(
          tester,
          message(text, event),
          onOpenLink: opened.add,
          previews: previews,
        );
        await tester.pumpAndSettle();
        expect(card, findsOneWidget, reason: event);
        expect(find.text('Opening hours'), findsOneWidget);
        // With the site's icon.
        expect(find.byKey(const ValueKey('link-icon')), findsOneWidget);
        await tester.tap(card);
        expect(opened, [Uri.parse('https://example.com/hours')]);
        await tester.pumpWidget(const SizedBox());
      }
      // Once for all, and shown again at once.
      expect(asked, ['https://example.com/hours']);
      await show(tester, message(text, 'welcome'), previews: previews);
      expect(card, findsOneWidget);

      await show(tester, message(text, 'group_renamed'), previews: previews);
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      // People's messages are encrypted: the server isn't asked.
      await show(
        tester,
        Message(id: 'm2', text: text, time: DateTime(2026), isMe: false),
        previews: previews,
      );
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(asked, hasLength(1));
    });

    testWidgets("the team's message is an incoming bubble", (tester) async {
      await show(tester, message('Hello there', 'admin_message'));
      expect(find.byKey(const ValueKey('announcement')), findsNothing);
      expect(
        tester.getTopLeft(find.text('Hello there')).dx,
        lessThan(tester.getSize(find.byType(Scaffold)).width / 4),
      );
      expect(find.text('3:42 PM'), findsOneWidget);
    });
  });
}
