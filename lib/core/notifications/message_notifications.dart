import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A new message, as its notification shows it.
class MessageNotice {
  final String chatId;
  final String senderId;
  final String senderName;

  /// The decrypted text, e.g. "Hi!" or "📷 Photo".
  final String text;

  /// Groups: the group's name, when this phone knows it.
  final String? chatTitle;
  final bool isGroup;
  final DateTime time;

  const MessageNotice({
    required this.chatId,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.time,
    this.chatTitle,
    this.isGroup = false,
  });
}

/// The app's own notifications for new messages (MOBILE_INTEGRATION §12).
/// On Android message pushes carry no alert: the app decrypts them and
/// shows them here, one notification per chat with its latest messages.
/// On iOS the app shows them here while it's open.
class MessageNotifications {
  MessageNotifications([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  Future<bool?>? _ready;
  bool _launchTaken = false;

  /// Told the chat of a notification the user taps while the app runs.
  void Function(String chatId)? onOpen;

  /// How many of a chat's messages its notification lists.
  static const _keep = 7;

  Future<void> init() async {
    await (_ready ??= _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_notification'),
        // FCM already asked for permission.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        final chatId = response.payload;
        if (chatId != null && chatId.isNotEmpty) onOpen?.call(chatId);
      },
    ));
  }

  Future<void> show(MessageNotice notice) async {
    await init();
    final id = idFor(notice.chatId);
    final sender = Person(name: notice.senderName, key: notice.senderId);
    final earlier = await _shownMessages(id);
    final messages = [...earlier, Message(notice.text, notice.time, sender)];
    final title = notice.chatTitle;
    await _plugin.show(
      id: id,
      title: title ?? notice.senderName,
      body: title == null
          ? notice.text
          : '${notice.senderName}: ${notice.text}',
      payload: notice.chatId,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'messages',
          'Messages',
          channelDescription: 'New messages',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          when: notice.time.millisecondsSinceEpoch,
          styleInformation: MessagingStyleInformation(
            const Person(name: 'You'),
            conversationTitle: title,
            groupConversation: notice.isGroup,
            messages: messages.length > _keep
                ? messages.sublist(messages.length - _keep)
                : messages,
          ),
        ),
        iOS: DarwinNotificationDetails(
          threadIdentifier: notice.chatId,
          subtitle: title == null ? null : notice.senderName,
        ),
      ),
    );
  }

  /// Android: the messages the chat's notification lists already.
  Future<List<Message>> _shownMessages(int id) async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return const [];
    try {
      final style = await android.getActiveNotificationMessagingStyle(id: id);
      return style?.messages ?? const [];
    } on Object catch (e) {
      debugPrint('Shown notification not read: $e');
      return const [];
    }
  }

  /// The chat was opened: its notification goes.
  Future<void> cancel(String chatId) async {
    try {
      await init();
      await _plugin.cancel(id: idFor(chatId));
    } on Object catch (e) {
      debugPrint('Notification not cancelled: $e');
    }
  }

  /// The chat whose notification started the app, if one did. Only asked
  /// once: later it's an old tap.
  Future<String?> launchedFrom() async {
    if (_launchTaken) return null;
    _launchTaken = true;
    await init();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) return null;
    return details?.notificationResponse?.payload;
  }

  /// The same number for a chat in every isolate and every run (FNV-1a).
  static int idFor(String chatId) {
    var hash = 0x811c9dc5;
    for (final unit in chatId.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }
}

final messageNotificationsProvider = Provider<MessageNotifications>(
  (ref) => MessageNotifications(),
);
