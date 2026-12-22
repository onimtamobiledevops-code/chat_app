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
import '../../connection/connection_notice.dart';
import '../../connection/connection_provider.dart';

/// The Calls tab: recent calls (`GET /calls/history`), with a button to
/// call back. Tapping a call opens its chat.
///
/// Calls are deleted from the user's Recents here (MOBILE_INTEGRATION §11
/// "Deleting calls from Recents"): swiped away, from a call's menu (a long
/// press), or several chosen at once. A search by name finds calls, and
/// "Select all" takes only those found.
class CallsScreen extends ConsumerStatefulWidget {
  const CallsScreen({super.key});

  @override
  ConsumerState<CallsScreen> createState() => _CallsScreenState();
}

class _CallsScreenState extends ConsumerState<CallsScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  String _query = '';

  /// The calls ticked while choosing some to delete; null otherwise.
  Set<String>? _selected;

  /// Older calls couldn't be loaded to search them.
  bool _olderFailed = false;

  /// How often each call came back after it couldn't be deleted: a swiped
  /// one comes back as a new row, not the one swiped away.
  final _cameBack = <String, int>{};

  CallHistoryNotifier get _history => ref.read(callHistoryProvider.notifier);

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool get _searching => _query.trim().isNotEmpty;

  /// Those of [calls] with what's searched for in their name.
  List<CallLogEntry> _found(List<CallLogEntry> calls) {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return calls;
    return [
      for (final call in calls)
        if (call.peer.name.toLowerCase().contains(query)) call,
    ];
  }

  void _onQuery(String text) => setState(() {
    _query = text;
    _olderFailed = false;
  });

  void _clearSearch() {
    _search.clear();
    _onQuery('');
  }

  /// A search looks through older calls too, a page at a time.
  Future<void> _loadOlder() async {
    if (!mounted) return;
    try {
      await _history.loadMore();
    } on Object catch (e) {
      debugPrint('Loading older calls to search failed: $e');
      if (mounted) setState(() => _olderFailed = true);
    }
  }

  // ───────────────────────── Deleting calls ─────────────────────────

  void _startSelecting(CallLogEntry call) {
    _searchFocus.unfocus();
    setState(() => _selected = {call.callId});
  }

  void _toggle(CallLogEntry call) => setState(() {
    final selected = _selected ??= {};
    if (!selected.remove(call.callId)) selected.add(call.callId);
  });

  void _stopSelecting() => setState(() => _selected = null);

  /// Ticks all of [found]: the calls the search shows.
  void _selectAll(List<CallLogEntry> found) => setState(
    () => (_selected ??= {}).addAll([for (final call in found) call.callId]),
  );

  Future<bool> _confirm(int count) async {
    final one = count == 1;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(one ? 'Delete this call?' : 'Delete $count calls?'),
            content: Text(
              one
                  ? "It's removed from your Recents on all your devices. "
                        'Others keep it in theirs.'
                  : "They're removed from your Recents on all your devices. "
                        'Others keep them in theirs.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
  }

  /// Deletes [ids]. Those that couldn't be deleted come back, and are
  /// [tickFailed] if they were chosen.
  Future<void> _delete(List<String> ids, {bool tickFailed = false}) async {
    final failed = await _history.delete(ids);
    if (!mounted || failed.isEmpty) return;
    setState(() {
      for (final id in failed) {
        _cameBack.update(id, (times) => times + 1, ifAbsent: () => 1);
      }
      if (tickFailed) _selected = {...?_selected, ...failed};
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            failed.length == 1
                ? "1 call couldn't be deleted. Try again."
                : "${failed.length} calls couldn't be deleted. Try again.",
          ),
          persist: false,
        ),
      );
  }

  /// The chosen calls, asked about first, in one request.
  Future<void> _deleteChosen(List<String> chosen) async {
    if (chosen.isEmpty || !await _confirm(chosen.length) || !mounted) return;
    setState(() => _selected = null);
    await _delete(chosen, tickFailed: true);
  }

  /// A call's menu, from a long press.
  Future<void> _menu(CallLogEntry call) async {
    final error = Theme.of(context).colorScheme.error;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.check_circle_outline_rounded),
              title: const Text('Select'),
              onTap: () => Navigator.of(context).pop('select'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: error),
              title: Text('Delete', style: TextStyle(color: error)),
              onTap: () => Navigator.of(context).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'select':
        _startSelecting(call);
      case 'delete':
        if (await _confirm(1) && mounted) await _delete([call.callId]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(callHistoryProvider);
    final page = history.value;
    final selected = _selected;
    final found = page == null ? const <CallLogEntry>[] : _found(page.calls);
    final chosen = [
      if (selected != null && page != null)
        for (final call in page.calls)
          if (selected.contains(call.callId)) call.callId,
    ];
    if (_searching &&
        page != null &&
        page.hasMore &&
        !page.loadingMore &&
        !_olderFailed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadOlder());
    }

    return PopScope(
      canPop: selected == null,
      // Back leaves choosing, without deleting.
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stopSelecting();
      },
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (selected == null)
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
              )
            else
              _SelectBar(
                count: chosen.length,
                canSelectAll: found.any((c) => !selected.contains(c.callId)),
                onCancel: _stopSelecting,
                onSelectAll: () => _selectAll(found),
                onDelete: () => _deleteChosen(chosen),
              ),
            const ConnectionNotice(),
            if (page != null && (page.calls.isNotEmpty || _searching))
              _searchBar(),
            Expanded(
              child: history.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                // No answer: the notice above says so, and it loads by
                // itself.
                error: (e, _) => isUnanswered(e)
                    ? const Center(child: CircularProgressIndicator())
                    : _Empty(
                        icon: Icons.error_outline_rounded,
                        title: "Couldn't load your calls",
                        message: e.toString(),
                        action: 'Try again',
                        onAction: () => ref.invalidate(callHistoryProvider),
                      ),
                data: (page) => RefreshIndicator(
                  onRefresh: _history.refresh,
                  child: page.calls.isEmpty && !_searching
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            _Empty(
                              icon: Icons.call_outlined,
                              title: 'No calls yet',
                              message:
                                  'Call someone from their chat with the '
                                  'phone or video button at the top.',
                            ),
                          ],
                        )
                      : found.isEmpty && !page.hasMore
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            _Empty(
                              icon: Icons.search_off_rounded,
                              title: 'No calls found',
                              message: 'No calls with "${_query.trim()}".',
                            ),
                          ],
                        )
                      : _list(page, found),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchBar() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
    child: TextField(
      key: const ValueKey('calls-search'),
      controller: _search,
      focusNode: _searchFocus,
      onTapOutside: (_) => _searchFocus.unfocus(),
      onChanged: _onQuery,
      decoration: InputDecoration(
        hintText: 'Search by name',
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                onPressed: _clearSearch,
                icon: const Icon(Icons.close_rounded),
              ),
      ),
    ),
  );

  Widget _list(CallHistory page, List<CallLogEntry> found) {
    final selected = _selected;
    final error = Theme.of(context).colorScheme.error;
    return NotificationListener<ScrollNotification>(
      onNotification: (scroll) {
        if (page.hasMore && scroll.metrics.extentAfter < 400) {
          _history.loadMore().catchError((Object _) {});
        }
        return false;
      },
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: found.length + (page.hasMore ? 1 : 0),
        itemBuilder: (context, i) {
          if (i == found.length) {
            return _searching && _olderFailed
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Center(
                      child: TextButton(
                        onPressed: () => setState(() => _olderFailed = false),
                        child: const Text('Search older calls'),
                      ),
                    ),
                  )
                : const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  );
          }
          final call = found[i];
          final tile = _CallTile(
            entry: call,
            selecting: selected != null,
            selected: selected?.contains(call.callId) ?? false,
            onToggle: () => _toggle(call),
            onMenu: () => _menu(call),
          );
          if (selected != null) return tile;
          final again = _cameBack[call.callId];
          return Dismissible(
            key: ValueKey(
              again == null
                  ? 'call-${call.callId}'
                  : 'call-${call.callId}-$again',
            ),
            direction: DismissDirection.endToStart,
            background: Container(
              color: error,
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Icon(
                Icons.delete_outline_rounded,
                color: Theme.of(context).colorScheme.onError,
              ),
            ),
            confirmDismiss: (_) => _confirm(1),
            onDismissed: (_) => _delete([call.callId]),
            child: tile,
          );
        },
      ),
    );
  }
}

/// In place of the title while choosing calls to delete.
class _SelectBar extends StatelessWidget {
  final int count;
  final bool canSelectAll;
  final VoidCallback onCancel;
  final VoidCallback onSelectAll;
  final VoidCallback onDelete;

  const _SelectBar({
    required this.count,
    required this.canSelectAll,
    required this.onCancel,
    required this.onSelectAll,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) => Padding(
    key: const ValueKey('calls-select-bar'),
    padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Cancel',
          onPressed: onCancel,
          icon: const Icon(Icons.close_rounded),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            '$count selected',
            key: const ValueKey('selected-count'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        TextButton(
          onPressed: canSelectAll ? onSelectAll : null,
          child: const Text('Select all'),
        ),
        IconButton(
          key: const ValueKey('delete-selected'),
          tooltip: 'Delete',
          color: Theme.of(context).colorScheme.error,
          onPressed: count == 0 ? null : onDelete,
          icon: const Icon(Icons.delete_outline_rounded),
        ),
      ],
    ),
  );
}

class _CallTile extends ConsumerWidget {
  final CallLogEntry entry;

  /// Calls are being chosen to delete: a tap ticks this one.
  final bool selecting;
  final bool selected;
  final VoidCallback onToggle;

  /// Its menu, from a long press.
  final VoidCallback onMenu;

  const _CallTile({
    required this.entry,
    required this.selecting,
    required this.selected,
    required this.onToggle,
    required this.onMenu,
  });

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

    final primary = Theme.of(context).colorScheme.primary;
    final avatar = Avatar(
      user: peer,
      size: 48,
      showOnline: false,
      previewOnTap: !selecting,
      group: entry.isGroup || entry.others.isEmpty,
    );
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      tileColor: selected ? primary.withValues(alpha: 0.12) : null,
      leading: !selecting
          ? avatar
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  key: ValueKey('tick-${entry.callId}'),
                  color: selected ? primary : context.subtext,
                  semanticLabel: selected ? 'Selected' : 'Not selected',
                ),
                const SizedBox(width: 12),
                avatar,
              ],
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
      trailing: selecting || !ref.watch(callingAvailableProvider)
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
      onTap: selecting
          ? onToggle
          : entry.chatId.isEmpty
          ? null
          : () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ChatScreen(chatId: entry.chatId, peer: peer),
              ),
            ),
      // A long press is a tap while choosing.
      onLongPress: selecting ? onToggle : onMenu,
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
