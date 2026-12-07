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
}
