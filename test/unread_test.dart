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
}
