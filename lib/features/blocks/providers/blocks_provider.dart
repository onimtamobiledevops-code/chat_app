import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../../data/repositories/blocks_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../chats/providers/chats_provider.dart';

/// The people the user blocked, newest first (MOBILE_INTEGRATION §6
/// "Blocking"). Fetched when first needed: for Settings → Blocked users, or
/// for a chat that isn't on the chat list to say so itself.
class BlockedUsersNotifier extends AsyncNotifier<List<User>> {
  BlocksRepository get _blocks => ref.read(blocksRepositoryProvider);

  @override
  Future<List<User>> build() async {
    final blocks = ref.watch(blocksRepositoryProvider);
    final userId = await ref.watch(
      authProvider.selectAsync((account) => account?.user.id),
    );
    if (userId == null) return const [];
    return blocks.blocked();
  }

  /// Fetches them again, keeping the current ones on screen meanwhile.
  Future<void> refresh() async {
    if (state.value == null) return ref.invalidateSelf();
    try {
      state = AsyncData(await _blocks.blocked());
    } on Object catch (e) {
      debugPrint('Refreshing blocked users failed: $e');
    }
  }

  /// Blocks [user]: their one-to-one chat leaves the chat list.
  Future<void> block(User user) async {
    await _blocks.block(user.id);
    _change((users) => [user, ...users.where((u) => u.id != user.id)]);
    ref.read(chatsProvider.notifier).showBlocked(user.id, true);
  }

  /// Unblocks [user], which brings their chat back.
  Future<void> unblock(User user) async {
    await _blocks.unblock(user.id);
    _change((users) => [...users.where((u) => u.id != user.id)]);
    final chats = ref.read(chatsProvider.notifier)..showBlocked(user.id, false);
    await chats.refresh();
  }

  void _change(List<User> Function(List<User>) change) {
    final users = state.value;
    // Still being fetched, maybe from before this change: fetch it again.
    if (users == null) return ref.invalidateSelf();
    state = AsyncData(change(users));
  }
}

final blockedUsersProvider =
    AsyncNotifierProvider<BlockedUsersNotifier, List<User>>(
      BlockedUsersNotifier.new,
      // The screen offers to try again.
      retry: (_, _) => null,
    );
