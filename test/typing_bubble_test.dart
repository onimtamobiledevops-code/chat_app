import 'package:chat_app/features/conversation/widgets/typing_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('TypingBubble renders 3 dots and animates smoothly', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: TypingBubble()),
      ),
    );

    final dots = find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).shape == BoxShape.circle,
    );
    expect(dots, findsNWidgets(3));

    final initialY = tester.getTopLeft(dots.first).dy;
    await tester.pump(const Duration(milliseconds: 250));
    final movedY = tester.getTopLeft(dots.first).dy;
    expect(movedY, isNot(equals(initialY)));
  });

  testWidgets('TypingBubble shows typist names in group chats', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TypingBubble(isGroup: true, typists: ['Kasun', 'Nimali']),
        ),
      ),
    );

    expect(find.text('Kasun, Nimali'), findsOneWidget);
  });
}
