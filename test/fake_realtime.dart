import 'dart:async';

import 'package:chat_app/core/notifications/message_notifications.dart';
import 'package:chat_app/core/notifications/push_notification_service.dart';
import 'package:chat_app/core/realtime/realtime_source.dart';

/// Firestore for tests: documents and collections set by the test, each
/// stream starting with its latest value, as Firestore's do.
class FakeRealtimeSource implements RealtimeSource {
  FakeRealtimeSource({this.signedInAs});

  /// The number the Firebase session's `chatPhone` claim says.
  String? signedInAs;
  final tokens = <String>[];
  int signOuts = 0;

  /// The next listener on these paths is turned away by the rules.
  final denyNext = <String>{};

  final _latest = <String, Object?>{};
  final _changes = StreamController<String>.broadcast();

  @override
  Future<bool> signIn(String phone, Future<String?> Function() token) async {
    if (signedInAs == phone) return true;
    final custom = await token();
    if (custom == null) return false;
    tokens.add(custom);
    signedInAs = phone;
    return true;
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    signedInAs = null;
  }

  void setDocument(String path, Map<String, dynamic>? data) {
    _latest[path] = data;
    _changes.add(path);
  }

  void setCollection(String path, List<Map<String, dynamic>> docs) {
    _latest[path] = docs;
    _changes.add(path);
  }

  Stream<T> _watch<T>(String path, T empty) {
    if (denyNext.remove(path)) {
      return Stream.error(const RealtimeDenied());
    }
    StreamSubscription<String>? changes;
    late final StreamController<T> values;
    values = StreamController<T>(
      onListen: () {
        values.add(_latest.containsKey(path) ? _latest[path] as T : empty);
        changes = _changes.stream
            .where((changed) => changed == path)
            .listen((_) => values.add(_latest[path] as T));
      },
      onCancel: () => changes?.cancel(),
    );
    return values.stream;
  }

  @override
  Stream<Map<String, dynamic>?> document(String path) =>
      _watch<Map<String, dynamic>?>(path, null);

  @override
  Stream<List<Map<String, dynamic>>> collection(String path) =>
      _watch<List<Map<String, dynamic>>>(path, const []);
}

/// FCM for tests: pushes arrive and are tapped when the test says.
class FakePushService implements PushNotificationService {
  final _foreground = StreamController<PushEvent>.broadcast();
  final _opened = StreamController<PushEvent>.broadcast();

  /// A push that arrives while the app is open, with the [title] and [body]
  /// of its alert if it has one.
  void arrive(Map<String, String> data, {String? title, String? body}) =>
      _foreground.add(PushEvent.fromData(data, title: title, body: body));

  /// The user taps a push alert while the app is in the background.
  void tap(Map<String, String> data) => _opened.add(PushEvent.fromData(data));

  @override
  Future<String?> token() async => 'fcm-token';

  @override
  Stream<String> get tokenRefreshes => const Stream.empty();

  @override
  Future<PushEvent?> openedFrom() async => null;

  @override
  Stream<PushEvent> get opened => _opened.stream;

  @override
  Stream<PushEvent> get foregroundEvents => _foreground.stream;
}

/// Records the notifications the app shows and takes away.
class FakeMessageNotifications extends MessageNotifications {
  final shown = <MessageNotice>[];

  /// Alerts from ChatWBee.
  final announced = <({String chatId, String title, String body})>[];
  final cancelled = <String>[];
  String? launchChat;

  @override
  Future<void> init() async {}

  @override
  Future<void> show(MessageNotice notice) async => shown.add(notice);

  @override
  Future<void> showAnnouncement({
    required String chatId,
    required String title,
    required String body,
  }) async => announced.add((chatId: chatId, title: title, body: body));

  @override
  Future<void> cancel(String chatId, {bool announcements = true}) async =>
      cancelled.add(chatId);

  /// Chats whose messages disappeared, with them: "chat message,message".
  final forgotten = <String>[];

  @override
  Future<void> forget(String chatId, Iterable<String> messageIds) async =>
      forgotten.add('$chatId ${(messageIds.toList()..sort()).join(',')}');

  @override
  Future<String?> launchedFrom() async {
    final chatId = launchChat;
    launchChat = null;
    return chatId;
  }
}
