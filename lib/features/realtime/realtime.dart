import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/notifications/push_notification_service.dart';
import '../../core/realtime/realtime_source.dart';
import '../../data/models/models.dart';
import '../../data/repositories/privacy_repository.dart';
import '../auth/providers/auth_provider.dart';
import '../privacy/providers/privacy_provider.dart';

/// Someone typing in a chat: their user id (phone number) and name.
typedef Typist = ({String id, String name});

/// This user's realtime session (MOBILE_INTEGRATION §13): signed in to
/// Firebase while the app is unlocked and linked, and the server's
/// documents as the screens need them.
class Realtime {
  Realtime(this._source, {required this.phone, required this.token});

  /// The server counts someone online only while it heard from them this
  /// recently (§6).
  static const lease = Duration(minutes: 3);

  /// A typing entry older than this is over.
  static const typingFresh = Duration(seconds: 6);

  /// A call event older than this has been dealt with.
  static const signalFresh = Duration(seconds: 60);

  final RealtimeSource _source;
  final String phone;

  /// A Firebase custom token from the server.
  final Future<String?> Function() token;

  Future<bool>? _signedInAgain;

  /// Signed in again already: turned away now, it's the rules for good.
  bool _triedAgain = false;

  Future<bool> start() => _source.signIn(phone, token);

  /// [open]'s values. If the rules turn the listener away, signs in again
  /// (once for the session) and attaches it again. Cancelling stops the
  /// Firestore listener at once.
  Stream<T> _watch<T>(Stream<T> Function() open) {
    StreamSubscription<T>? listening;
    var again = false, reattaching = false;
    late final StreamController<T> values;
    void attach() {
      listening = open().listen(
        values.add,
        onError: (Object e, StackTrace stack) {
          if (e is! RealtimeDenied || again || _triedAgain) {
            values.addError(e, stack);
            return;
          }
          // A turned-away listener ends; this one is attached again.
          again = reattaching = true;
          unawaited(listening?.cancel());
          (_signedInAgain ??= () async {
            try {
              await _source.signOut();
              return await start();
            } finally {
              _triedAgain = true;
            }
          }()).then(
            (signedIn) {
              reattaching = false;
              if (values.isClosed) return;
              if (signedIn && values.hasListener) {
                attach();
              } else {
                values.close();
              }
            },
            onError: (Object e, StackTrace stack) {
              reattaching = false;
              if (values.isClosed) return;
              values
                ..addError(e, stack)
                ..close();
            },
          );
        },
        onDone: () {
          if (!reattaching) values.close();
        },
      );
    }

    values = StreamController<T>(
      onListen: attach,
      onPause: () => listening?.pause(),
      onResume: () => listening?.resume(),
      onCancel: () => listening?.cancel(),
    );
    return values.stream;
  }

  /// [userId]'s profile and presence. Online only while the server heard
  /// from them in the last [lease]: looked at again every minute, as that
  /// runs out without the document changing. Without their picture: the
  /// document is the same for everyone, also for those they blocked, so
  /// pictures come from the API only (MOBILE_INTEGRATION §6 "Blocking").
  Stream<User> user(String userId) {
    Map<String, dynamic>? doc;
    StreamSubscription<Object?>? listening;
    Timer? recheck;
    late final StreamController<User> users;
    void show() {
      final data = doc;
      if (data == null) return;
      final seen = data['lastSeen'] is DateTime
          ? data['lastSeen'] as DateTime
          : null;
      users.add(
        User.fromJson({
          'userId': userId,
          'name': data['name'] is String ? data['name'] : null,
          'about': data['about'] is String ? data['about'] : null,
          'isOnline':
              data['isOnline'] == true &&
              seen != null &&
              clock.now().difference(seen) < lease,
          'onlineOn': data['onlineOn'],
          'lastSeen': seen?.toUtc().toIso8601String(),
        }),
      );
    }

    users = StreamController<User>(
      onListen: () {
        listening = _watch(() => _source.document('users/$userId')).listen((
          data,
        ) {
          doc = data;
          show();
        }, onError: users.addError);
        recheck = Timer.periodic(const Duration(minutes: 1), (_) => show());
      },
      onCancel: () async {
        recheck?.cancel();
        await listening?.cancel();
      },
    );
    return users.stream;
  }

  /// Who's typing in [chatId] now, not counting this user, by name.
  ///
  /// An entry counts for [typingFresh] after it last changed here. Not by
  /// its `updatedAt` alone: the phone's clock may not match the server's.
  Stream<List<Typist>> typing(String chatId) {
    final changedAt = <String, DateTime>{};
    final updated = <String, Object?>{};
    final names = <String, String>{};
    var shown = const <Typist>[];
    var opening = true;
    StreamSubscription<Object?>? listening;
    Timer? tick;
    late final StreamController<List<Typist>> typists;
    void show() {
      final now = clock.now();
      final typing = <Typist>[
        for (final entry in changedAt.entries)
          if (now.difference(entry.value) < typingFresh)
            (id: entry.key, name: names[entry.key]!),
      ]..sort((a, b) => a.name.compareTo(b.name));
      if (listEquals(typing, shown)) return;
      shown = typing;
      typists.add(typing);
    }

    typists = StreamController<List<Typist>>(
      onListen: () {
        typists.add(shown);
        listening = _watch(() => _source.collection('chats/$chatId/typing'))
            .listen((docs) {
              final now = clock.now();
              final present = <String>{};
              for (final doc in docs) {
                final userId = doc['userId'];
                if (userId is! String || userId == phone) continue;
                present.add(userId);
                final at = doc['updatedAt'];
                final name = doc['userName'];
                names[userId] = name is String && name.trim().isNotEmpty
                    ? name.trim()
                    : userId;
                if (!updated.containsKey(userId)) {
                  // Already there when the chat opened: only if it's
                  // recent. Added since: they just started, unless it's
                  // long over (the server's copy after a cached one).
                  final within = opening
                      ? typingFresh
                      : const Duration(minutes: 1);
                  if (at is DateTime && now.difference(at) < within) {
                    changedAt[userId] = now;
                  }
                } else if (updated[userId] != at) {
                  changedAt[userId] = now;
                }
                updated[userId] = at;
              }
              for (final gone in {...updated.keys}.difference(present)) {
                updated.remove(gone);
                changedAt.remove(gone);
              }
              opening = false;
              show();
            }, onError: typists.addError);
        tick = Timer.periodic(const Duration(seconds: 1), (_) => show());
      },
      onCancel: () async {
        tick?.cancel();
        await listening?.cancel();
      },
    );
    return typists.stream;
  }

  /// Call events for this user, as pushes: the latest one, when it's new.
  Stream<PushEvent> callSignals() => _watch(
    () => _source.document('callSignals/$phone'),
  ).where(_fresh).map((data) => PushEvent.fromData(data!));

  /// How often the server's notices changed since this was listened to:
  /// 0 at first, and one more each time.
  Stream<int> noticeChanges() {
    var changes = 0;
    // The document holds only a counter, not the notices themselves.
    return _watch(
      () => _source.document('appLive/notices'),
    ).map((_) => changes++);
  }

  static bool _fresh(Map<String, dynamic>? data) {
    final sentAt = switch (data?['sentAt']) {
      final num ms => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
      final DateTime at => at,
      final String text => DateTime.tryParse(text),
      _ => null,
    };
    return sentAt != null && clock.now().difference(sentAt).abs() < signalFresh;
  }
}

/// Where the Firestore documents come from. Tests put a fake here.
final realtimeSourceProvider = Provider<RealtimeSource>(
  (ref) => FirestoreRealtime(),
);

/// The realtime session while the app is unlocked and linked. `null`
/// without one: before unlocking, on a pending device, in the empty app
/// after a wrong PIN, or when the server can't give a token right now
/// (502/503, offline), when it tries again in [retryAfter]. Pushes and
/// polling carry on meanwhile.
final realtimeProvider = FutureProvider<Realtime?>((ref) async {
  final phone = ref.watch(
    authProvider.select((auth) {
      final account = auth.value;
      return account != null && account.canUseApp ? account.user.id : null;
    }),
  );
  if (phone == null) return null;
  try {
    final api = ref.watch(apiClientProvider);
    final realtime = Realtime(
      ref.watch(realtimeSourceProvider),
      phone: phone,
      token: () async =>
          (await api.get('/auth/firebase-token'))['token'] as String?,
    );
    return await realtime.start() ? realtime : null;
  } on Object catch (e) {
    debugPrint('Realtime updates not started: $e');
    final again = Timer(retryAfter, ref.invalidateSelf);
    ref.onDispose(again.cancel);
    return null;
  }
});

const retryAfter = Duration(minutes: 1);

/// Who's typing in a chat now, besides the user. Nobody while the user
/// hides their own typing (MOBILE_INTEGRATION §7 "Privacy settings").
final typingProvider = StreamProvider.autoDispose.family<List<Typist>, String>((
  ref,
  chatId,
) {
  final hiding = ref.watch(
    privacyProvider.select(hidden(PrivacySwitch.typing)),
  );
  final realtime = ref.watch(realtimeProvider).value;
  if (realtime == null || hiding) return Stream.value(const []);
  return realtime.typing(chatId);
});

/// "typing…" in a 1:1 chat; in a group, who.
String typingLabel(List<Typist> typists, {required bool isGroup}) {
  if (!isGroup || typists.isEmpty) return 'typing…';
  return switch (typists) {
    [final one] => '${one.name} is typing…',
    [final one, final two] => '${one.name} and ${two.name} are typing…',
    _ => '${typists.length} people are typing…',
  };
}
