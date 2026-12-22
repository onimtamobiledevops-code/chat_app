import 'dart:convert';

import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/auth/providers/auth_provider.dart';
import 'package:chat_app/features/chats/widgets/chat_tile.dart';
import 'package:chat_app/features/presence/presence.dart';
import 'package:chat_app/features/profile/view/profile_screen.dart';
import 'package:chat_app/shared/widgets/avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubAuthNotifier extends AuthNotifier {
  _StubAuthNotifier(this._account);

  final Account _account;

  @override
  Future<Account?> build() async => _account;
}

// 1x1 transparent PNG.
final _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

Account _accountWithUser(User user) => Account(
  user: user,
  status: AccountStatus.approved,
  device: const DeviceStatus(
    signalDeviceId: 1,
    role: DeviceRole.primary,
    pinStatus: PinStatus.unlocked,
  ),
);

Future<void> _pumpProfile(WidgetTester tester, User user) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authProvider.overrideWith(
          () => _StubAuthNotifier(_accountWithUser(user)),
        ),
      ],
      child: const MaterialApp(home: ProfileScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('tapping profile photo opens popup and closes it', (
    tester,
  ) async {
    await _pumpProfile(
      tester,
      User(id: '+94771234567', name: 'Tharindu', photoBytes: _pngBytes),
    );

    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.byType(Avatar));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('tapping avatar without photo shows enlarged avatar popup', (
    tester,
  ) async {
    await _pumpProfile(
      tester,
      const User(id: '+94771234567', name: 'Tharindu'),
    );

    await tester.tap(find.byType(Avatar));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(
      find.descendant(of: find.byType(Dialog), matching: find.byType(Avatar)),
      findsOneWidget,
    );
  });

  testWidgets('tapping another user avatar on ChatTile opens photo popup', (
    tester,
  ) async {
    var openedChat = false;
    final peer = User(id: '+94770000001', name: 'Kasun', photoBytes: _pngBytes);
    final chat = Chat(
      id: 'c1',
      user: peer,
      lastMessage: Message(
        id: 'm1',
        text: 'Hi',
        time: DateTime(2026, 12, 1),
        isMe: false,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          presenceProvider.overrideWith((ref, id) => Stream.value(peer)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ChatTile(chat: chat, onTap: () => openedChat = true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Avatar));
    await tester.pumpAndSettle();

    expect(openedChat, isFalse);
    expect(find.byType(Dialog), findsOneWidget);
    expect(
      find.descendant(of: find.byType(Dialog), matching: find.text('Kasun')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(Dialog), matching: find.byType(Image)),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);

    await tester.tap(find.text('Kasun'));
    await tester.pumpAndSettle();
    expect(openedChat, isTrue);
  });

  testWidgets('a group without a photo shows a people icon, as on WhatsApp', (
    tester,
  ) async {
    final chat = Chat(
      id: 'g1',
      isGroup: true,
      user: const User(id: 'g1', name: 'Office Team'),
      lastMessage: Message(
        id: 'm1',
        text: 'Hi',
        time: DateTime(2026, 12, 1),
        isMe: false,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ChatTile(chat: chat, onTap: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.group_rounded), findsOneWidget);
    expect(find.text('OT'), findsNothing);

    // Its enlarged picture too.
    await tester.tap(find.byType(Avatar));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byIcon(Icons.group_rounded),
      ),
      findsOneWidget,
    );

    // A person without a photo keeps their initials.
    await tester.pumpWidget(
      const MaterialApp(
        home: Avatar(
          user: User(id: '+94770000001', name: 'Office Team'),
        ),
      ),
    );
    expect(find.text('OT'), findsOneWidget);
    expect(find.byIcon(Icons.group_rounded), findsNothing);
  });
}
