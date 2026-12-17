import 'package:clock/clock.dart';

import '../../data/models/models.dart';

/// When to ask again whether the user's messages were delivered, as no
/// push says so (MOBILE_INTEGRATION §8): each time it's offered while one
/// of them was sent in the last [fastFor], then only every [slowEvery].
/// One sent to someone who blocked the user is never delivered, and would
/// otherwise be asked about every few seconds for good (§6 "Blocking").
class TickPacing {
  static const fastFor = Duration(minutes: 2);
  static const slowEvery = Duration(minutes: 1);

  DateTime? _askedAt;

  /// Whether to ask now about [waiting], the messages not delivered yet.
  bool shouldAsk(Iterable<Message> waiting) {
    if (waiting.isEmpty) return false;
    final now = clock.now();
    final asked = _askedAt;
    final recent = waiting.any((m) => now.difference(m.time) < fastFor);
    if (!recent && asked != null && now.difference(asked) < slowEvery) {
      return false;
    }
    _askedAt = now;
    return true;
  }
}
