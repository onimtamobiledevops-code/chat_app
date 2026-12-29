import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/format.dart';
import '../../data/models/models.dart';
import '../../data/repositories/privacy_repository.dart';
import '../../data/repositories/profile_repository.dart';
import '../../shared/widgets/avatar.dart';
import '../privacy/providers/privacy_provider.dart';
import '../realtime/realtime.dart';

/// How often to ask the API whether someone on screen is online, while
/// there are no realtime updates (MOBILE_INTEGRATION §13).
const presenceEvery = Duration(seconds: 20);

/// [userId] as the server last saw them: online, or when they were last.
/// Live from Firestore's `users/{phone}` while the app has a realtime
/// session; otherwise asked again every [presenceEvery] while anything
/// shows it.
final presenceProvider = StreamProvider.autoDispose.family<User, String>((
  ref,
  userId,
) {
  // Hiding their own, the user sees nobody's: not even Firestore's
  // documents (MOBILE_INTEGRATION §7 "Privacy settings").
  if (ref.watch(privacyProvider.select(hidden(PrivacySwitch.lastSeen)))) {
    return Stream.value(User(id: userId, name: userId));
  }
  final realtime = ref.watch(realtimeProvider).value;
  final profiles = ref.watch(profileRepositoryProvider);
  if (realtime == null) return _polled(profiles, userId);
  return _orPolled(realtime.user(userId), () => _polled(profiles, userId));
});

/// [live]'s users; if it fails (e.g. the rules turn it away), [polled]'s.
Stream<User> _orPolled(Stream<User> live, Stream<User> Function() polled) {
  StreamSubscription<User>? listening;
  late final StreamController<User> users;
  users = StreamController<User>(
    onListen: () {
      listening = live.listen(
        users.add,
        onError: (Object e) {
          debugPrint('Live presence failed, asking instead: $e');
          unawaited(listening?.cancel());
          listening = polled().listen(users.add);
        },
      );
    },
    onCancel: () => listening?.cancel(),
  );
  return users.stream;
}

Stream<User> _polled(ProfileRepository profiles, String userId) {
  var live = true;
  Timer? next;
  late final StreamController<User> users;
  Future<void> check() async {
    try {
      final user = await profiles.user(userId);
      if (live) users.add(user);
    } on Object catch (e) {
      // The next check may work.
      debugPrint('Presence of $userId not read: $e');
    }
    if (live) next = Timer(presenceEvery, check);
  }

  users = StreamController<User>(
    onListen: check,
    onCancel: () {
      live = false;
      next?.cancel();
    },
  );
  return users.stream;
}

/// Whether the user hides their last seen, and so sees nobody's.
bool _hidden(WidgetRef ref) =>
    ref.watch(privacyProvider.select(hidden(PrivacySwitch.lastSeen)));

/// Whether [user] is online: the latest check, or what came with them.
bool isOnlineNow(WidgetRef ref, User user) =>
    !_hidden(ref) &&
    (ref.watch(presenceProvider(user.id)).value?.isOnline ?? user.isOnline);

/// What [user] is online on now. Empty when they aren't, or the server
/// doesn't say.
List<OnlineOn> onlineOnNow(WidgetRef ref, User user) {
  if (_hidden(ref)) return const [];
  final live = ref.watch(presenceProvider(user.id)).value ?? user;
  return live.isOnline ? live.onlineOn : const [];
}

/// "online", "last seen today at 9:41 AM", or `null` if not known: also
/// when either of them hides it, as WhatsApp shows nothing then.
String? presenceLabel(WidgetRef ref, User user) {
  if (_hidden(ref)) return null;
  final live = ref.watch(presenceProvider(user.id)).value ?? user;
  if (live.isOnline) return 'online';
  final seen = live.lastSeen;
  return seen == null ? null : formatLastSeen(seen);
}

/// A phone, a computer or both, beside "online" (MOBILE_INTEGRATION §6
/// "Presence"). Nothing when it isn't known.
class OnlineOnIcons extends StatelessWidget {
  final List<OnlineOn> devices;
  final double size;

  const OnlineOnIcons(this.devices, {super.key, this.size = 14});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final device in devices)
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Icon(
            switch (device) {
              OnlineOn.mobile => Icons.smartphone_rounded,
              OnlineOn.web => Icons.computer_rounded,
            },
            size: size,
            color: AppColors.accent,
            semanticLabel: switch (device) {
              OnlineOn.mobile => 'on their phone',
              OnlineOn.web => 'on a computer',
            },
          ),
        ),
    ],
  );
}

/// [Avatar] with the green dot while [user] is online.
class PresenceAvatar extends ConsumerWidget {
  final User user;
  final double size;
  final bool ring;
  final bool previewOnTap;
  final VoidCallback? onTap;

  const PresenceAvatar({
    super.key,
    required this.user,
    this.size = 52,
    this.ring = false,
    this.previewOnTap = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) => Avatar(
    user: user.copyWith(isOnline: isOnlineNow(ref, user)),
    size: size,
    ring: ring,
    previewOnTap: previewOnTap,
    onTap: onTap,
  );
}
