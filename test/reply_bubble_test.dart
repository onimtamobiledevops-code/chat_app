import 'package:chat_app/core/theme/app_theme.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('reply bubble stretches quote card and places timestamp right', (
    tester,
  ) async {
    String? jumpedTo;
    final message = Message(
      id: 'm2',
      text: 'Hi',
      time: DateTime(2026, 12, 11, 12, 16),
      isMe: true,
      replyTo: const ReplyTo(messageId: 'm1', senderId: 'me', preview: '10000'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(14),
            child: MessageBubble(
              message: message,
              nameOf: (_) => 'You',
              onOpenQuote: (id) => jumpedTo = id,
            ),
          ),
        ),
      ),
    );

    final quoteFinder = find.byKey(const ValueKey('quote-m1'));
    expect(quoteFinder, findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    expect(find.text('10000'), findsOneWidget);
    expect(find.text('Hi'), findsOneWidget);

    final quoteRect = tester.getRect(quoteFinder);
    final textRect = tester.getRect(find.text('Hi'));
    final timeRect = tester.getRect(find.textContaining('12:16'));

    expect(quoteRect.width, greaterThanOrEqualTo(150));
    expect(textRect.left, lessThan(timeRect.left));
    expect(timeRect.right, greaterThan(textRect.right));

    await tester.tap(quoteFinder);
    expect(jumpedTo, 'm1');
  });

  testWidgets('incoming long reply bubble lays out cleanly', (tester) async {
    final message = Message(
      id: 'm3',
      text: 'This is a longer reply message that wraps onto multiple lines.',
      time: DateTime(2026, 12, 11, 12, 18),
      isMe: false,
      replyTo: const ReplyTo(
        messageId: 'm0',
        senderId: 'u2',
        preview: 'Original message preview text',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(14),
            child: MessageBubble(
              message: message,
              nameOf: (_) => 'Kasun',
              onOpenQuote: (_) {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Kasun'), findsOneWidget);
    expect(find.text('Original message preview text'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
