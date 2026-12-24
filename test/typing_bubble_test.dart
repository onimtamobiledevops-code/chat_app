import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/conversation/widgets/typing_bubble.dart';
import 'package:chat_app/shared/widgets/avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('TypingBubble renders 3 dots and animates smoothly', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TypingBubble())),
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

  testWidgets('in a group, the photos of who is typing come before the dots, '
      'as on WhatsApp', (tester) async {
    const kasun = User(id: '+94770000001', name: 'Kasun Perera');
    const nimali = User(id: '+94770000002', name: 'Nimali Silva');
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: TypingBubble(people: [kasun, nimali])),
      ),
    );

    expect(find.byType(Avatar), findsNWidgets(2));
    expect(find.text('KP'), findsOneWidget);
    expect(find.text('NS'), findsOneWidget);
    // No names over the dots: the header says who.
    expect(find.text('Kasun Perera'), findsNothing);
    // The photos are left of the bubble, the second over the first.
    expect(
      tester.getCenter(find.text('KP')).dx,
      lessThan(tester.getCenter(find.text('NS')).dx),
    );

    // Five typing: two photos and "+3".
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TypingBubble(
            people: [
              for (var i = 1; i <= 5; i++)
                User(id: '+9477000000$i', name: 'Person $i'),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(Avatar), findsNWidgets(2));
    expect(find.text('+3'), findsOneWidget);
  });

  testWidgets('in a 1:1 chat, only the dots', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: TypingBubble())),
    );
    expect(find.byType(Avatar), findsNothing);
  });
}
