import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:chat_app/features/conversation/widgets/message_search.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const kasun = Mention('+94771234568', 'Kasun Silva');
  const nimal = Mention('+94771234569', 'Nimal');

  test('only names still in the text are mentioned, once each', () {
    expect(
      Mention.stillIn('Hi @Kasun Silva and @Kasun Silva', [kasun, kasun]),
      [kasun],
    );
    // Picked, then deleted again.
    expect(Mention.stillIn('Hi everyone', [kasun]), isEmpty);
    expect(Mention.stillIn('@Nimal, @Kasun Silva', [nimal, kasun]), [
      nimal,
      kasun,
    ]);
  });

  test("the payload's names come first; the server can add numbers", () {
    final mentions = Mention.parse(
      [kasun.toJson(), 'junk'],
      ['+94771234568', '+94771234570'],
    );
    expect(mentions, [kasun, const Mention('+94771234570', '')]);
    expect(Mention.parse(null, null), isEmpty);
  });

  test('a mention is highlighted, the longest name first', () {
    const mention = TextStyle(fontWeight: FontWeight.w600);
    const me = TextStyle(fontWeight: FontWeight.w800);
    final spans = mentionSpans(
      'Hi @Nimal Perera and @Nimal!',
      const [
        Mention('+94771234569', 'Nimal'),
        Mention('+94771234567', 'Nimal Perera'),
      ],
      mention: mention,
      me: me,
      myId: '+94771234567',
    ).cast<TextSpan>();
    expect(
      [for (final span in spans) span.text],
      ['Hi ', '@Nimal Perera', ' and ', '@Nimal', '!'],
    );
    expect(spans.elementAt(1).style, me);
    expect(spans.elementAt(3).style, mention);
    expect(spans.first.style, isNull);
  });

  group('chat search', () {
    const found = TextStyle(backgroundColor: Colors.yellow);
    const mention = TextStyle(fontWeight: FontWeight.w600);

    test('marks every match, also inside a mention, ignoring case', () {
      const text = 'Hi @Nimal, nimal is here. NIMAL!';
      final spans = highlightSpans(
        mentionSpans(text, const [nimal], mention: mention, me: mention),
        text,
        'nimal',
        found,
      ).cast<TextSpan>();
      expect(spans.map((s) => s.text).join(), text);
      final marked = [
        for (final span in spans)
          if (span.style?.backgroundColor == Colors.yellow) span,
      ];
      expect(marked.map((s) => s.text), ['Nimal', 'nimal', 'NIMAL']);
      // The mention keeps its own style too.
      expect(marked.first.style?.fontWeight, FontWeight.w600);
    });

    test('finds text and file names, newest first, never hidden ones', () {
      Message message(
        String id,
        String text, {
        MessageKind kind = MessageKind.text,
        MessageAttachment? attachment,
      }) => Message(
        id: id,
        text: text,
        time: DateTime(2026, 12, 7),
        isMe: false,
        kind: kind,
        attachment: attachment,
      );
      final messages = [
        message('1', 'Match eka 2.30ta'),
        message('2', 'match', kind: MessageKind.deleted),
        message('3', Message.lockedText, kind: MessageKind.locked),
        message(
          '4',
          '',
          attachment: const MessageAttachment(
            kind: AttachmentKind.file,
            fileName: 'match-tickets.pdf',
          ),
        ),
        message('5', 'See you'),
        message('6', 'MATCH day'),
      ];
      expect(searchMessages(messages, 'match'), ['6', '4', '1']);
      expect(searchMessages(messages, '  '), isEmpty);
      expect(searchMessages(messages, '2.3'), ['1']); // not a pattern
    });
  });
}
