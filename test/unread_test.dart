import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/conversation/providers/conversation_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Message said(
    String id, {
    bool isMe = false,
    MessageKind kind = MessageKind.text,
  }) => Message(
    id: id,
    text: id,
    time: DateTime(2026, 12, 18),
    isMe: isMe,
    senderId: isMe ? 'me' : '+94770000001',
    kind: kind,
  );

  group('"N unread messages" goes', () {
    final messages = [
      said('a'),
      said('b', isMe: true),
      said('c'),
      said('key', kind: MessageKind.callKey),
      said('group-line', kind: MessageKind.system),
      said('d'),
      said('e', isMe: true),
      said('f'),
    ];

    test('at the oldest of the newest ones from others', () {
      expect(firstUnread(messages, 1), (id: 'f', complete: true));
      expect(firstUnread(messages, 2), (id: 'd', complete: true));
      // A call's key counts, as the server counts it, but isn't shown: the
      // next one that is.
      expect(firstUnread(messages, 3), (id: 'group-line', complete: true));
      expect(firstUnread(messages, 4), (id: 'c', complete: true));
      expect(firstUnread(messages, 5), (id: 'a', complete: true));
    });

    test('at the oldest loaded while there are more', () {
      expect(firstUnread(messages, 9), (id: 'a', complete: false));
    });

    test('nowhere without any', () {
      expect(firstUnread(messages, 0), isNull);
      expect(firstUnread(const [], 3), isNull);
      expect(firstUnread([said('mine', isMe: true)], 1), isNull);
    });
  });

  group("WhatsApp's \"@\" in a group goes to", () {
    const me = '+94771234567';
    Message naming(
      String id, {
      bool isMe = false,
      String who = me,
      MessageKind kind = MessageKind.text,
    }) => Message(
      id: id,
      text: '$id @Demo User',
      time: DateTime(2026, 12, 24),
      isMe: isMe,
      senderId: isMe ? me : '+94770000001',
      kind: kind,
      mentions: [Mention(who, 'Demo User')],
    );
    final messages = [
      naming('read'),
      said('a'),
      naming('first'),
      naming('mine', isMe: true),
      naming('gone', kind: MessageKind.deleted),
      naming('someone-else', who: '+94770000002'),
      said('b'),
      naming('second'),
    ];

    test('the unread ones naming the user, oldest first', () {
      expect(unreadMentions(messages, 6, me), ['first', 'second']);
      expect(unreadMentions(messages, 1, me), ['second']);
      // All of them unread: the one before too.
      expect(unreadMentions(messages, 7, me), ['read', 'first', 'second']);
    });

    test('nowhere without any unread, or signed out', () {
      expect(unreadMentions(messages, 0, me), isEmpty);
      expect(unreadMentions(messages, 6, null), isEmpty);
      expect(unreadMentions([said('x'), said('y')], 2, me), isEmpty);
    });

    test('not the user\'s own, deleted ones or those naming others', () {
      expect(namesUser(messages[2], me), isTrue);
      for (final m in messages.sublist(3, 6)) {
        expect(namesUser(m, me), isFalse, reason: m.id);
      }
    });
  });
}
