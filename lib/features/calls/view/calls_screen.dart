import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/call_models.dart';
import '../../../data/repositories/calls_repository.dart';
import '../../../shared/widgets/app_logo.dart';
import '../../../shared/widgets/avatar.dart';
import '../../conversation/view/chat_screen.dart';
import '../providers/call_history_provider.dart';
import 'call_overlay.dart';

/// The Calls tab: recent calls (`GET /calls/history`), with a button to
/// call back. Tapping a call opens its chat.
class CallsScreen extends ConsumerWidget {
  const CallsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(callHistoryProvider);
    final notifier = ref.read(callHistoryProvider.notifier);

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Row(
              children: [
                const AppLogo(markSize: 38),
                const SizedBox(width: 12),
                Text(
                  'Calls',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ],
            ),
          ),
          Expanded(
            child: history.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => _Empty(
                icon: Icons.error_outline_rounded,
                title: "Couldn't load your calls",
                message: e.toString(),
                action: 'Try again',
                onAction: () => ref.invalidate(callHistoryProvider),
              ),
              data: (page) => RefreshIndicator(
                onRefresh: notifier.refresh,
                child: page.calls.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: const [
                          _Empty(
                            icon: Icons.call_outlined,
                            title: 'No calls yet',
                            message:
                                'Call someone from their chat with the phone '
                                'or video button at the top.',
                          ),
                        ],
                      )
                    : NotificationListener<ScrollNotification>(
                        onNotification: (scroll) {
                          if (page.hasMore &&
                              scroll.metrics.extentAfter < 400) {
                            notifier.loadMore().catchError((Object _) {});
                          }
                          return false;
                        },
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.only(bottom: 24),
                          itemCount: page.calls.length + (page.hasMore ? 1 : 0),
                          itemBuilder: (context, i) => i == page.calls.length
                              ? const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                )
                              : _CallTile(entry: page.calls[i]),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CallTile extends ConsumerWidget {
  final CallLogEntry entry;

  const _CallTile({required this.entry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final peer = entry.peer;
    final missed = entry.isMissed;
    final duration = entry.duration;
    final what = switch (entry.status) {
      // Only a call to someone can be missed (MOBILE_INTEGRATION §11
      // "Missed calls and unanswered calls").
      CallLogStatus.missed ||
      CallLogStatus.declined when entry.outgoing => 'No answer',
      CallLogStatus.missed => 'Missed',
      CallLogStatus.declined => 'You declined',
      CallLogStatus.ringing => 'Ringing',
      CallLogStatus.ongoing => 'On now',
      CallLogStatus.completed when duration != null => formatDuration(duration),
      CallLogStatus.completed => entry.outgoing ? 'Outgoing' : 'Incoming',
    };

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      leading: Avatar(
        user: peer,
        size: 48,
        showOnline: false,
        previewOnTap: true,
      ),
      title: Text(
        peer.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: missed ? Colors.redAccent : null,
        ),
      ),
      subtitle: Row(
        children: [
          Icon(
            entry.outgoing
                ? Icons.call_made_rounded
                : missed
                ? Icons.call_missed_rounded
                : Icons.call_received_rounded,
            size: 16,
            color: missed ? Colors.redAccent : AppColors.accent,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              '${formatChatTime(entry.time)} · $what',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.subtext),
            ),
          ),
        ],
      ),
      // Calling isn't set up on the server (a 503): no button to call back.
      trailing: !ref.watch(callingAvailableProvider)
          ? null
          : IconButton(
              tooltip: entry.type.isVideo ? 'Video call' : 'Voice call',
              color: Theme.of(context).colorScheme.primary,
              icon: Icon(
                entry.type.isVideo
                    ? Icons.videocam_rounded
                    : Icons.call_rounded,
              ),
              onPressed: entry.chatId.isEmpty
                  ? null
                  : () => placeCall(
                      context,
                      ref,
                      chatId: entry.chatId,
                      peer: peer,
                      isGroup: entry.isGroup,
                      type: entry.type,
                    ),
            ),
      onTap: entry.chatId.isEmpty
          ? null
          : () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ChatScreen(chatId: entry.chatId, peer: peer),
              ),
            ),
    );
  }
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? action;
  final VoidCallback? onAction;

  const _Empty({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(32, 72, 32, 32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.subtext, height: 1.4),
        ),
        if (action != null) ...[
          const SizedBox(height: 12),
          TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ],
    ),
  );
}
