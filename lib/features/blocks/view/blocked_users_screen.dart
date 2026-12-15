import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/avatar.dart';
import '../providers/blocks_provider.dart';
import '../widgets/block_actions.dart';

/// Settings → Blocked users (MOBILE_INTEGRATION §6 "Blocking"): everyone
/// the user blocked, newest first, to unblock.
class BlockedUsersScreen extends ConsumerStatefulWidget {
  const BlockedUsersScreen({super.key});

  @override
  ConsumerState<BlockedUsersScreen> createState() => _BlockedUsersScreenState();
}

class _BlockedUsersScreenState extends ConsumerState<BlockedUsersScreen> {
  @override
  void initState() {
    super.initState();
    // Fetched before: again, as another device may have changed it.
    final fetched = ref.exists(blockedUsersProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && fetched) ref.read(blockedUsersProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final blocked = ref.watch(blockedUsersProvider);
    final subtext = TextStyle(color: context.subtext, height: 1.4);

    return Scaffold(
      appBar: AppBar(title: const Text('Blocked users')),
      body: SafeArea(
        top: false,
        child: blocked.when(
          data: (users) => users.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(28, 24, 28, 72),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.block_rounded,
                          size: 48,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'No blocked users',
                          style: Theme.of(context).textTheme.titleMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'To block someone, open your chat with them, tap ⋮ '
                          'and choose "Block".',
                          style: subtext,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: users.length + 1,
                  itemBuilder: (_, i) {
                    if (i == 0) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                        child: Text(
                          "You and the people here can't message or call each "
                          "other one-to-one. Groups aren't affected.",
                          style: subtext,
                        ),
                      );
                    }
                    final user = users[i - 1];
                    return ListTile(
                      key: ValueKey('blocked-${user.id}'),
                      contentPadding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
                      leading: Avatar(user: user, size: 48, showOnline: false),
                      title: Text(
                        user.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      // Without a name, the title is the number already.
                      subtitle: user.name == user.id ? null : Text(user.id),
                      trailing: UnblockButton(user),
                    );
                  },
                ),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text("Blocked users couldn't load", style: subtext),
                TextButton(
                  onPressed: () => ref.invalidate(blockedUsersProvider),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
