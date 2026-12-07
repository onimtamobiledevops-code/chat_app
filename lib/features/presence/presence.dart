import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/format.dart';
import '../../data/models/models.dart';
import '../../data/repositories/profile_repository.dart';
import '../../shared/widgets/avatar.dart';

/// How often to ask whether someone on screen is online. Presence has no
/// push without Firestore (MOBILE_INTEGRATION §13), and the app signs in
/// with the server's own code, not Firebase, so it asks the API.
const presenceEvery = Duration(seconds: 20);

/// [userId] as the server last saw them: online, or when they were last.
/// Checked again every [presenceEvery] while anything shows it.
final presenceProvider = FutureProvider.autoDispose.family<User, String>(
  (ref, userId) async {
    final again = Timer(presenceEvery, ref.invalidateSelf);
    ref.onDispose(again.cancel);
    return ref.watch(profileRepositoryProvider).user(userId);
  },
  // Not straight away when it fails: on the next check.
  retry: (_, _) => null,
);

/// Whether [user] is online: the latest check, or what came with them.
bool isOnlineNow(WidgetRef ref, User user) =>
    ref.watch(presenceProvider(user.id)).value?.isOnline ?? user.isOnline;

/// "online", "last seen today at 9:41 AM", or `null` if not known.
String? presenceLabel(WidgetRef ref, User user) {
  final live = ref.watch(presenceProvider(user.id)).value ?? user;
  if (live.isOnline) return 'online';
  final seen = live.lastSeen;
  return seen == null ? null : formatLastSeen(seen);
}

/// [Avatar] with the green dot while [user] is online.
class PresenceAvatar extends ConsumerWidget {
  final User user;
  final double size;
  final bool ring;

  const PresenceAvatar({
    super.key,
    required this.user,
    this.size = 52,
    this.ring = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) => Avatar(
    user: user.copyWith(isOnline: isOnlineNow(ref, user)),
    size: size,
    ring: ring,
  );
}
