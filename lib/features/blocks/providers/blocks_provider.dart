import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../../data/repositories/blocks_repository.dart';
import '../../auth/providers/unlocked_data.dart';
import '../../chats/providers/chats_provider.dart';

/// The people the user blocked, newest first (MOBILE_INTEGRATION §6
/// "Blocking"). Fetched when first needed: for Settings → Blocked users, or
/// for a chat that isn't on the chat list to say so itself.
class BlockedUsersNotifier extends AsyncNotifier<List<User>>
    with UnlockedData<List<User>> {
  BlocksRepository get _blocks => ref.read(blocksRepositoryProvider);

  @override
  List<User> get nothing => const [];

  @override
  Future<List<User>> fetch() => _blocks.blocked();

  /// Blocks [user]: their one-to-one chat leaves the chat list.
  Future<void> block(User user) async {
    final asked = session;
    await _blocks.block(user.id);
    if (!isStill(asked)) return;
    _change((users) => [user, ...users.where((u) => u.id != user.id)]);
    ref.read(chatsProvider.notifier).showBlocked(user.id, true);
  }

  /// Unblocks [user], which brings their chat back.
  Future<void> unblock(User user) async {
    final asked = session;
    await _blocks.unblock(user.id);
    if (!isStill(asked)) return;
    _change((users) => [...users.where((u) => u.id != user.id)]);
    final chats = ref.read(chatsProvider.notifier)..showBlocked(user.id, false);
    await chats.refresh();
  }

  void _change(List<User> Function(List<User>) change) {
    final users = state.value;
    // Still being fetched, maybe from before this change: fetch it again.
    if (users == null || state.isLoading) return ref.invalidateSelf();
    show(change(users));
  }
}

final blockedUsersProvider =
    AsyncNotifierProvider<BlockedUsersNotifier, List<User>>(
      BlockedUsersNotifier.new,
      // The screen offers to try again.
      retry: (_, _) => null,
    );
