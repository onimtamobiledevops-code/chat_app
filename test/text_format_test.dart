import 'package:chat_app/core/utils/text_format.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/features/conversation/widgets/formatted_text.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:chat_app/features/conversation/widgets/message_search.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The formatted pieces of [text], e.g. `['bold:hello']`.
List<String> _styled(String text) => [
  for (final run in parseFormatting(text))
    if (!run.marker && run.isFormatted)
      '${[if (run.bold) 'bold', if (run.italic) 'italic', if (run.strike) 'strike', if (run.code) 'code', if (run.block) 'block'].join('+')}'
          ':${text.substring(run.start, run.end)}',
];

/// The span of [root] that reads [text].
TextSpan _span(InlineSpan root, String text) {
  TextSpan? found;
  root.visitChildren((span) {
    if (span is TextSpan && span.text == text) found = span;
    return found == null;
  });
  expect(found, isNotNull, reason: 'no span reads "$text"');
  return found!;
}

void main() {
  group('parseFormatting', () {
    test('bold, italic and strikethrough, as on WhatsApp', () {
      expect(_styled('*hello*'), ['bold:hello']);
      expect(_styled('_hello_'), ['italic:hello']);
      expect(_styled('~hello~'), ['strike:hello']);
      expect(plainText('*hello* _there_ ~you~'), 'hello there you');
    });

    test('bold and italic together, either way round', () {
      expect(_styled('*_hello_*'), ['bold+italic:hello']);
      expect(_styled('_*hello*_'), ['bold+italic:hello']);
      expect(plainText('*_hello_*'), 'hello');
      expect(_styled('_a *b* c_'), ['italic:a ', 'bold+italic:b', 'italic: c']);
    });

    test('inside a sentence, next to punctuation', () {
      expect(_styled('I said *yes*, ok'), ['bold:yes']);
      expect(plainText('I said *yes*, ok'), 'I said yes, ok');
      expect(_styled('(*one*) and *two words*!'), [
        'bold:one',
        'bold:two words',
      ]);
    });

    test('leaves markers that are not at the edge of a word', () {
      for (final text in [
        '2*3*4',
        'snake_case_name',
        '**',
        '* not bold *',
        '*not bold *',
        '* not bold*',
        '*half',
        'a ~ b ~ c',
        'Sri*Lanka*',
      ]) {
        expect(hasFormatting(text), isFalse, reason: text);
        expect(plainText(text), text, reason: text);
      }
    });

    test('stays on one line', () {
      expect(hasFormatting('*one\ntwo*'), isFalse);
      expect(_styled('*one*\n*two*'), ['bold:one', 'bold:two']);
    });

    test('Sinhala', () {
      expect(_styled('*ආයුබෝවන්*'), ['bold:ආයුබෝවන්']);
      expect(_styled('_කොහොමද_ ~යාළුවා~'), ['italic:කොහොමද', 'strike:යාළුවා']);
      expect(hasFormatting('ආ*යු*බෝ'), isFalse);
    });

    test('monospace, in a line or a block over several', () {
      expect(_styled('run `flutter test` now'), ['code:flutter test']);
      expect(plainText('run `flutter test` now'), 'run flutter test now');
      expect(_styled('```a = 1\nb = 2```'), ['block:a = 1\nb = 2']);
      // A block on lines of its own, and right beside a word.
      expect(_styled('See:\n```\nx\n\ny\n```\nok'), ['block:\nx\n\ny\n']);
      expect(_styled('a```b```c'), ['block:b']);
      expect(plainText('a```b```c'), 'abc');
      for (final text in [
        '`half',
        '` a `',
        '`a\nb`',
        'a`b`',
        '``',
        '```half',
        '``````',
      ]) {
        expect(hasFormatting(text), isFalse, reason: text);
        expect(plainText(text), text, reason: text);
      }
    });

    test('nothing is formatted inside monospace, but it can be bold', () {
      expect(_styled('`a *b* _c_`'), ['code:a *b* _c_']);
      expect(plainText('`a *b* _c_`'), 'a *b* _c_');
      expect(_styled('```*a* `b` ~c~```'), ['block:*a* `b` ~c~']);
      expect(_styled('*see `x` there*'), [
        'bold:see ',
        'bold+code:x',
        'bold: there',
      ]);
      expect(_styled('_```x```_'), ['italic+block:x']);
      // Only what's in it: not what comes after.
      expect(_styled('`a` *b*'), ['code:a', 'bold:b']);
    });

    test('nothing is formatted inside a web address', () {
      for (final text in [
        'https://a.lk/_x_',
        'https://a.lk/_x_/menu',
        'https://a.lk/*x*?q=~y~',
        'go to www.a.lk/_x_ now',
        'https://a.lk/_x_.',
      ]) {
        expect(hasFormatting(text), isFalse, reason: text);
        expect(plainText(text), text, reason: text);
      }
      // Around one, it is.
      expect(_styled('*https://a.lk/b_c*'), ['bold:https://a.lk/b_c']);
      expect(_styled('_https://a.lk/b_, ok'), ['italic:https://a.lk/b']);
      expect(_styled('*see https://a.lk/x*y now*'), [
        'bold:see https://a.lk/x*y now',
      ]);
      expect(_styled('_a_ https://a.lk/_x_ _b_'), ['italic:a', 'italic:b']);
    });

    test('runs cover the whole text, in order', () {
      for (final text in [
        'x *a _b_ c* ~d~ y',
        '*a `b` ```c\nd``` e* https://a.lk/_x_ `f`',
        '``` `*_~ **__~~`` ```*',
        '',
      ]) {
        var at = 0;
        for (final run in parseFormatting(text)) {
          expect(run.start, at, reason: text);
          expect(run.end, greaterThan(run.start), reason: text);
          at = run.end;
        }
        expect(at, text.length, reason: text);
      }
    });

    test('a very long message is read quickly', () {
      for (final text in [
        '*a `b https://a.lk/_x_ c_d ~e ' * 5000, // 150,000 long
        'https://a.lk/${'*' * 150000}a',
        '*a* ' * 37500,
      ]) {
        final watch = Stopwatch()..start();
        parseFormatting(text);
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      }
    });
  });

  test('previews and notifications read without the markers', () {
    final message = Message(
      id: 'm1',
      text: '*Hi* _there_',
      time: DateTime(2026, 12, 9),
      isMe: true,
    );
    expect(message.preview, 'Hi there');
    expect(
      ChatWBeeChatRepository.previewOf({'text': '*Look*'}, 'image'),
      '📷 Look',
    );
    expect(ChatWBeeChatRepository.previewOf({'text': '~old~'}, 'text'), 'old');
  });

  test('search finds formatted text as it reads', () {
    final message = Message(
      id: 'm1',
      text: '*hello* world',
      time: DateTime(2026, 12, 9),
      isMe: true,
    );
    expect(messageMatches(message, 'hello world'), isTrue);
  });

  test('styleSpans keeps the styles already there', () {
    const mention = TextStyle(color: Colors.blue);
    final spans = styleSpans(
      [
        const TextSpan(text: 'hi '),
        const TextSpan(text: '@Nimal', style: mention),
        const TextSpan(text: ' ok'),
      ],
      [(start: 0, end: 9, style: const TextStyle(fontWeight: FontWeight.w700))],
    );
    expect(
      [for (final s in spans) (s as TextSpan).text],
      ['hi ', '@Nimal', ' ok'],
    );
    final name = spans[1] as TextSpan;
    expect(name.style!.color, Colors.blue);
    expect(name.style!.fontWeight, FontWeight.w700);
    expect((spans[2] as TextSpan).style, isNull);
  });

  testWidgets('a bubble shows the formatting, not the markers', (tester) async {
    final message = Message(
      id: 'm1',
      text: 'say *hello* ~now~',
      time: DateTime(2026, 12, 9, 10),
      isMe: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: MessageBubble(message: message)),
        ),
      ),
    );
    expect(find.text('say hello now', findRichText: true), findsOneWidget);
    expect(find.textContaining('*'), findsNothing);
    final text = tester.widget<RichText>(
      find.text('say hello now', findRichText: true),
    );
    expect(_span(text.text, 'hello').style!.fontWeight, FontWeight.w700);
    expect(
      _span(text.text, 'now').style!.decoration,
      TextDecoration.lineThrough,
    );
  });

  testWidgets('code is in monospace in a bubble, as it was written', (
    tester,
  ) async {
    final message = Message(
      id: 'm1',
      text: 'run `a *b*` then\n```c\n  d```',
      time: DateTime(2026, 12, 16, 10),
      isMe: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: MessageBubble(message: message)),
        ),
      ),
    );
    const shown = 'run a *b* then\nc\n  d';
    final text = tester
        .widget<RichText>(find.text(shown, findRichText: true))
        .text;
    final code = _span(text, 'a *b*').style!;
    expect(code.fontFamily, 'monospace');
    expect(code.fontFamilyFallback, contains('Menlo'));
    expect(code.backgroundColor, isNotNull);
    expect(_span(text, 'c\n  d').style!.fontFamily, 'monospace');
    expect(_span(text, 'run ').style?.fontFamily, isNull);
  });

  testWidgets('the composer shows the formatting and keeps the markers', (
    tester,
  ) async {
    final controller = FormattingTextController(text: 'say *hi*');
    addTearDown(controller.dispose);
    late TextSpan span;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            span = controller.buildTextSpan(
              context: context,
              style: const TextStyle(color: Colors.black),
              withComposing: false,
            );
            return const SizedBox();
          },
        ),
      ),
    );
    expect(span.toPlainText(), 'say *hi*');
    expect(_span(span, 'hi').style!.fontWeight, FontWeight.w700);
    expect(_span(span, '*').style!.color!.a, lessThan(1));
  });
}
