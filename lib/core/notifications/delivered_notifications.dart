import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A notification iOS showed itself for a push, while the app was away: a
/// message the Notification Service Extension opened, or an alert from
/// ChatWBee (MOBILE_INTEGRATION §12). Each message has its own.
@immutable
class DeliveredNotice {
  /// The notification's own id, to remove it.
  final String id;

  /// The push's `action`, e.g. `new_message`.
  final String action;
  final String? chatId;
  final String? messageId;

  /// When the message was sent, as the push says; else when it came.
  final DateTime sentAt;

  /// When it disappears, if the push says (MOBILE_INTEGRATION §7
  /// "Disappearing messages").
  final DateTime? expiresAt;

  const DeliveredNotice({
    required this.id,
    required this.action,
    required this.sentAt,
    this.chatId,
    this.messageId,
    this.expiresAt,
  });

  /// As AppDelegate lists it; `null` if it isn't one.
  static DeliveredNotice? fromMap(Object? map) {
    if (map is! Map) return null;
    final id = map['id'], action = map['action'], sentAt = map['sentAt'];
    if (id is! String || action is! String || sentAt is! num) return null;
    String? text(Object? value) =>
        value is String && value.isNotEmpty ? value : null;
    return DeliveredNotice(
      id: id,
      action: action,
      chatId: text(map['chatId']),
      messageId: text(map['messageId']),
      sentAt: DateTime.fromMillisecondsSinceEpoch(sentAt.toInt()),
      expiresAt: DateTime.tryParse(text(map['expiresAt']) ?? '')?.toLocal(),
    );
  }

  /// A new message's, not an alert's.
  bool get isMessage => action == 'new_message' || action == 'mention';

  @override
  String toString() => 'DeliveredNotice($id, $action, $chatId, $messageId)';
}

/// iOS: the notifications the phone showed itself for pushes. The app's own
/// ([MessageNotifications]) can't see or remove them, so they'd stay after
/// their chat was opened, or their message disappeared. Nothing elsewhere:
/// on Android the app shows every one itself.
class DeliveredNotifications {
  const DeliveredNotifications({
    MethodChannel channel = const MethodChannel(
      'chatwbee/delivered_notifications',
    ),
  }) : _channel = channel;

  final MethodChannel _channel;

  bool get _isIOS => defaultTargetPlatform == TargetPlatform.iOS;

  Future<List<DeliveredNotice>> list() async {
    if (!_isIOS) return const [];
    try {
      final shown = await _channel.invokeListMethod<Object?>('list');
      return [
        for (final map in shown ?? const <Object?>[])
          ?DeliveredNotice.fromMap(map),
      ];
    } on Object catch (e) {
      debugPrint('Delivered notifications not read: $e');
      return const [];
    }
  }

  Future<void> remove(Iterable<String> ids) async {
    final list = ids.toList();
    if (!_isIOS || list.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('remove', list);
    } on Object catch (e) {
      debugPrint('Delivered notifications not removed: $e');
    }
  }

  /// Removes those [test] picks.
  Future<void> removeWhere(bool Function(DeliveredNotice notice) test) async {
    if (!_isIOS) return;
    await remove([
      for (final notice in await list())
        if (test(notice)) notice.id,
    ]);
  }
}

final deliveredNotificationsProvider = Provider<DeliveredNotifications>(
  (ref) => const DeliveredNotifications(),
);
