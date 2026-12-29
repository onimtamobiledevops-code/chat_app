import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/notifications/delivered_notifications.dart';
import '../../../core/notifications/message_notifications.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../../data/repositories/e2ee_repository.dart';
import 'chats_provider.dart';

/// Forgets what this phone kept of messages that disappeared
/// (MOBILE_INTEGRATION §7 "Disappearing messages"): their text, their files
/// and their notifications, as soon as their time comes, also in chats
/// that aren't open. The open chat and the chat list take them off the
/// screen themselves.
///
/// On iOS the phone itself shows the messages that come while the app is
/// away, and the app never reads them: theirs go when the push said, else
/// as long after they were sent as their chat's timer ([timerOf]). Only
/// while the app runs: iOS doesn't wake it for this.
class DisappearingSweeper {
  DisappearingSweeper({
    required E2eeRepository e2ee,
    required AttachmentRepository attachments,
    required MessageNotifications notifications,
    DeliveredNotifications delivered = const DeliveredNotifications(),
    int Function(String chatId)? timerOf,
  }) : _e2ee = e2ee,
       _attachments = attachments,
       _notifications = notifications,
       _delivered = delivered,
       _timerOf = timerOf ?? ((_) => 0) {
    _noted = e2ee.expiriesNoted.listen(_onNoted);
  }

  final E2eeRepository _e2ee;
  final AttachmentRepository _attachments;
  final MessageNotifications _notifications;
  final DeliveredNotifications _delivered;

  /// A chat's `disappearingSeconds`, as last listed; 0 if not known.
  final int Function(String chatId) _timerOf;
  late final StreamSubscription<DateTime> _noted;

  Timer? _next;
  DateTime? _nextAt;
  bool _sweeping = false;
  bool _again = false;
  bool _disposed = false;

  /// A message to be forgotten sooner than the next one was.
  void _onNoted(DateTime at) {
    final next = _nextAt;
    if (_sweeping) {
      _again = true;
    } else if (next == null || at.isBefore(next)) {
      _wakeAt(at);
    }
  }

  /// Forgets the messages whose time has come, then waits for the next.
  Future<void> sweep() async {
    if (_disposed) return;
    if (_sweeping) {
      _again = true;
      return;
    }
    _sweeping = true;
    try {
      do {
        _again = false;
        await _sweepOnce();
      } while (_again && !_disposed);
    } finally {
      _sweeping = false;
    }
  }

  Future<void> _sweepOnce() async {
    try {
      final gone = await _e2ee.forgetExpired();
      for (final message in gone) {
        try {
          await _attachments.forget(message.messageId);
        } on Object catch (e) {
          debugPrint('File of ${message.messageId} stayed: $e');
        }
      }
      final byChat = <String, Set<String>>{};
      for (final message in gone) {
        final chatId = message.chatId;
        if (chatId != null) {
          byChat.putIfAbsent(chatId, () => {}).add(message.messageId);
        }
      }
      for (final MapEntry(key: chatId, value: ids) in byChat.entries) {
        await _notifications.forget(chatId, ids);
      }
      final next = await _e2ee.nextExpiry();
      final shown = await _sweepDelivered();
      if (!_disposed) _wakeAt(_sooner(next, shown));
    } on Object catch (e) {
      debugPrint('Forgetting messages that disappeared failed: $e');
    }
  }

  /// Removes the notifications iOS showed whose messages disappeared.
  /// Returns when the next one does.
  Future<DateTime?> _sweepDelivered() async {
    final now = clock.now();
    final gone = <String>[];
    DateTime? next;
    for (final notice in await _delivered.list()) {
      if (!notice.isMessage) continue;
      final chatId = notice.chatId;
      final seconds = chatId == null ? 0 : _timerOf(chatId);
      final at =
          notice.expiresAt ??
          (seconds > 0 ? notice.sentAt.add(Duration(seconds: seconds)) : null);
      if (at == null) continue;
      if (at.isAfter(now)) {
        next = _sooner(next, at);
      } else {
        gone.add(notice.id);
      }
    }
    await _delivered.remove(gone);
    return next;
  }

  static DateTime? _sooner(DateTime? a, DateTime? b) =>
      a == null || (b != null && b.isBefore(a)) ? b : a;

  void _wakeAt(DateTime? at) {
    _next?.cancel();
    _nextAt = at;
    if (at == null || _disposed) return;
    final wait = at.difference(clock.now());
    _next = Timer(wait.isNegative ? Duration.zero : wait, sweep);
  }

  void dispose() {
    _disposed = true;
    _next?.cancel();
    _noted.cancel();
  }
}

/// Listened to by AuthGate for as long as the app runs. Swept again when
/// the app is unlocked, and when the chats' timers are listed.
final disappearingProvider = Provider<DisappearingSweeper>((ref) {
  final sweeper = DisappearingSweeper(
    e2ee: ref.watch(e2eeRepositoryProvider),
    attachments: ref.watch(attachmentRepositoryProvider),
    notifications: ref.watch(messageNotificationsProvider),
    delivered: ref.watch(deliveredNotificationsProvider),
    timerOf: (chatId) =>
        ref.read(chatNoticesProvider)[chatId]?.disappearingSeconds ?? 0,
  );
  ref.onDispose(sweeper.dispose);
  unawaited(sweeper.sweep());
  return sweeper;
});
