import 'package:chat_app/core/utils/format.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('"last seen" reads like WhatsApp', () {
    final now = DateTime(2026, 12, 7, 15);
    expect(
      formatLastSeen(DateTime(2026, 12, 7, 9, 41), now: now),
      'last seen today at 9:41 AM',
    );
    expect(
      formatLastSeen(DateTime(2026, 12, 6, 22, 3), now: now),
      'last seen yesterday at 10:03 PM',
    );
    expect(
      formatLastSeen(DateTime(2026, 11, 30, 8), now: now),
      'last seen on 30/11/26',
    );
  });

  test('a user from the API says when they were last seen', () {
    final user = User.fromJson({
      'userId': '+94771234567',
      'name': 'Kasun',
      'isOnline': false,
      'lastSeen': '2026-12-07T04:11:00.000Z',
    });
    expect(user.isOnline, isFalse);
    expect(user.lastSeen, DateTime.utc(2026, 12, 7, 4, 11).toLocal());
    expect(User.fromJson({'userId': '1', 'name': 'A'}).lastSeen, isNull);
  });

  test('a user says what they are online on, if the server does', () {
    List<OnlineOn> on(Object? value) =>
        User.fromJson({'userId': '1', 'name': 'A', 'onlineOn': value}).onlineOn;
    expect(on(['mobile']), [OnlineOn.mobile]);
    expect(on(['web', 'mobile']), [OnlineOn.mobile, OnlineOn.web]);
    expect(on(['web', 'web', 'watch']), [OnlineOn.web]);
    expect(on(const []), isEmpty);
    expect(on(null), isEmpty);
    expect(on('mobile'), isEmpty);
  });
}
