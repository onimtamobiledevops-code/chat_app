import 'package:chat_app/core/theme/app_theme.dart';
import 'package:chat_app/core/utils/emoji.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a message of only emoji', () {
    test('counts each once: with its skin tone, as a flag or a family', () {
      expect(emojiOnly('😅'), 1);
      expect(emojiOnly('😅😅'), 2);
      expect(emojiOnly(' 😅 😅😅\n'), 3);
      expect(emojiOnly('👍🏽'), 1);
      expect(emojiOnly('🇱🇰'), 1);
      expect(emojiOnly('👨‍👩‍👧'), 1);
      expect(emojiOnly('❤️'), 1);
      expect(emojiOnly('1️⃣'), 1);
    });

    test('is not one with anything else in it', () {
      expect(emojiOnly('Hi 😅'), 0);
      expect(emojiOnly('😅!'), 0);
      expect(emojiOnly(''), 0);
      expect(emojiOnly('   '), 0);
      // Shown as text, not emoji.
      expect(emojiOnly('©'), 0);
      expect(emojiOnly('1'), 0);
      expect(emojiOnly('#'), 0);
    });

    test('is bigger, the fewer there are, up to ten', () {
      expect(emojiScale(0), 1);
      expect(emojiScale(1), greaterThan(emojiScale(2)));
      expect(emojiScale(2), greaterThan(emojiScale(3)));
      expect(emojiScale(3), greaterThan(emojiScale(4)));
      expect(emojiScale(10), greaterThan(1));
      expect(emojiScale(11), 1);
    });
  });

  group('in the chat, as on WhatsApp', () {
    var n = 0;
    Message message(
      String text, {
      bool isMe = true,
      bool forwarded = false,
      ReplyTo? replyTo,
      List<Reaction> reactions = const [],
    }) => Message(
      id: 'm${n++}',
      text: text,
      time: DateTime(2026, 12, 18, 9, 53),
      isMe: isMe,
      senderId: isMe ? 'me' : 'x',
      senderName: 'Nimal',
      cursor: n,
      isForwarded: forwarded,
      replyTo: replyTo,
      reactions: reactions,
    );

    Future<void> show(
      WidgetTester tester,
      Message message, {
      bool showSender = false,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: MessageBubble(message: message, showSender: showSender),
        ),
      ),
    );

    final alone = find.byKey(const ValueKey('lone-emoji'));
    double sizeOf(WidgetTester tester, String text) =>
        tester.widget<Text>(find.text(text)).style!.fontSize!;

    testWidgets('one emoji is big, without its bubble, its time under it', (
      tester,
    ) async {
      await show(tester, message('😅'));
      expect(alone, findsOneWidget);
      expect(sizeOf(tester, '😅'), 15 * emojiScale(1));
      final emoji = tester.getRect(find.text('😅'));
      final time = tester.getRect(find.text('9:53 AM'));
      expect(time.top, greaterThanOrEqualTo(emoji.bottom));
      // Its reactions under its time, not on it.
      await show(tester, message('😅', reactions: const [Reaction('x', '❤️')]));
      await tester.pumpAndSettle(); // the reactions grow in
      expect(
        tester.getRect(find.byKey(const ValueKey('reactions'))).top,
        greaterThanOrEqualTo(tester.getRect(find.text('9:53 AM')).bottom),
      );
      // Someone else's too, and with spaces round it.
      await show(tester, message(' 👍🏽 ', isMe: false));
      expect(alone, findsOneWidget);
    });

    testWidgets('a few are bigger than text, in their bubble', (tester) async {
      await show(tester, message('😅😅'));
      expect(alone, findsNothing);
      expect(sizeOf(tester, '😅😅'), 15 * emojiScale(2));
      await show(tester, message('😅😅😅😅😅'));
      expect(sizeOf(tester, '😅😅😅😅😅'), 15 * emojiScale(5));
    });

    testWidgets('with words, they are text', (tester) async {
      await show(tester, message('Hi 😅'));
      expect(alone, findsNothing);
      expect(sizeOf(tester, 'Hi 😅'), 15);
    });

    testWidgets('one with something above it keeps its bubble', (tester) async {
      await show(tester, message('😂', forwarded: true));
      expect(alone, findsNothing);
      expect(find.text('Forwarded'), findsOneWidget);
      expect(sizeOf(tester, '😂'), 15 * emojiScale(1));

      await show(tester, message('😂', isMe: false), showSender: true);
      expect(alone, findsNothing);
      expect(find.text('Nimal'), findsOneWidget);

      // A reply's quote: as usual.
      await show(
        tester,
        message(
          '😂',
          replyTo: const ReplyTo(messageId: 'q', preview: 'Look at this'),
        ),
      );
      expect(alone, findsNothing);
      expect(sizeOf(tester, '😂'), 15);
    });
  });
}
