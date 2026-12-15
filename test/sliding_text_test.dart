import 'package:chat_app/shared/widgets/sliding_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const seen = 'last seen today at 9:41 AM';

  Future<void> pump(
    WidgetTester tester,
    String text, {
    required double width,
    String lead = '',
    bool still = false,
  }) => tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            // As in the chat's header, with icons after it.
            child: Row(
              children: [
                Flexible(
                  child: SlidingText(
                    text,
                    lead: lead,
                    style: const TextStyle(fontSize: 10),
                  ),
                ),
                const SizedBox(key: ValueKey('icon'), width: 10, height: 10),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  double left(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dx;
  double right(WidgetTester tester, String text) =>
      tester.getTopRight(find.text(text)).dx;

  // The test font is as wide as it's high: 10 a letter.
  testWidgets('a line too long for its place slides along to its end', (
    tester,
  ) async {
    await pump(tester, seen, width: 210);
    expect(right(tester, seen), greaterThan(200));

    // In, then still for a while to be read.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 710));
    await tester.pump(); // Its time to be read starts.
    await tester.pump(const Duration(milliseconds: 900));
    expect(left(tester, seen), 0);

    await tester.pump(const Duration(milliseconds: 1000));
    expect(left(tester, seen), inExclusiveRange(-60, 0));
    await tester.pumpAndSettle();
    expect(left(tester, seen), -60);
    expect(right(tester, seen), 200);

    // With more room, e.g. the phone turned, it's all there again.
    await pump(tester, seen, width: 400);
    await tester.pumpAndSettle();
    expect(left(tester, seen), 0);
  });

  testWidgets('what it can do without slides away whole', (tester) async {
    const lead = 'last seen '; // 100 wide
    await pump(tester, seen, width: 210, lead: lead);
    await tester.pumpAndSettle();
    expect(left(tester, seen), -100); // "today at 9:41 AM"

    // Not if there's room for it, nor if the rest is too long by itself.
    await pump(tester, seen, width: 400, lead: lead);
    await tester.pumpAndSettle();
    expect(left(tester, seen), 0);
    await pump(tester, seen, width: 110, lead: lead);
    await tester.pumpAndSettle();
    expect(right(tester, seen), 100);

    const other = 'End-to-end encrypted here';
    await pump(tester, other, width: 210, lead: lead);
    await tester.pumpAndSettle();
    expect(right(tester, other), 200);
  });

  testWidgets('a line that fits slides in, and again when it changes', (
    tester,
  ) async {
    await pump(tester, seen, width: 400);
    // Waits for the screen to open.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final from = left(tester, seen);
    expect(from, greaterThan(0));
    await tester.pumpAndSettle();
    expect(left(tester, seen), 0);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('icon'))).dx,
      right(tester, seen),
    );

    await pump(tester, 'online', width: 400);
    expect(left(tester, 'online'), from);
    expect(find.text(seen), findsNothing);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(left(tester, 'online'), inExclusiveRange(0, from));
    await tester.pumpAndSettle();
    expect(left(tester, 'online'), 0);
  });

  testWidgets('it stays still for people who turned animations off', (
    tester,
  ) async {
    await pump(tester, seen, width: 210, still: true);
    expect(tester.hasRunningAnimations, isFalse);
    expect(left(tester, seen), 0);
    expect(right(tester, seen), lessThanOrEqualTo(200));
  });
}
