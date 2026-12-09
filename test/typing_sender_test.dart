import 'package:chat_app/features/realtime/typing_sender.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> sent;
  late TypingSender typing;

  setUp(() {
    sent = [];
    typing = TypingSender((chatId, isTyping) async {
      sent.add('$chatId $isTyping');
    });
  });
  tearDown(() => typing.dispose());

  testWidgets('says typing at most every 3 seconds while keys are pressed, '
      'and stops 4 seconds after the last one', (tester) async {
    for (var second = 0; second <= 7; second++) {
      typing.onTextChanged('c1', 'Hello' * (second + 1));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(sent, ['c1 true', 'c1 true', 'c1 true']); // at 0, 3 and 6 s

    await tester.pump(const Duration(seconds: 2)); // 3 s since the last key
    expect(sent, hasLength(3));
    await tester.pump(const Duration(seconds: 1));
    expect(sent.last, 'c1 false');

    // Typing again starts over at once.
    typing.onTextChanged('c1', 'Hello again');
    expect(sent.last, 'c1 true');
    await tester.pump(const Duration(seconds: 4));
    expect(sent, hasLength(6));
  });

  testWidgets('emptying the box stops at once', (tester) async {
    typing.onTextChanged('c1', 'Hi');
    typing.onTextChanged('c1', '  ');
    expect(sent, ['c1 true', 'c1 false']);
    await tester.pump(const Duration(seconds: 5));
    expect(sent, hasLength(2));
  });

  testWidgets('stops only what it started', (tester) async {
    await typing.stop();
    typing.onTextChanged('c1', '');
    expect(sent, isEmpty);

    typing.onTextChanged('c1', 'Hi');
    await typing.stop(); // sent, left or the app went away
    await typing.stop();
    expect(sent, ['c1 true', 'c1 false']);
    await tester.pump(const Duration(seconds: 5));
    expect(sent, hasLength(2));
  });

  testWidgets('typing in another chat stops the first', (tester) async {
    typing.onTextChanged('c1', 'Hi');
    typing.onTextChanged('c2', 'Hi');
    expect(sent, ['c1 true', 'c1 false', 'c2 true']);
    await tester.pump(const Duration(seconds: 4));
    expect(sent.last, 'c2 false');
  });

  testWidgets('a failed update is not an error', (tester) async {
    final failing = TypingSender((_, _) async => throw Exception('offline'));
    addTearDown(failing.dispose);
    failing.onTextChanged('c1', 'Hi');
    await failing.stop();
    await tester.pump(const Duration(seconds: 5));
  });
}
