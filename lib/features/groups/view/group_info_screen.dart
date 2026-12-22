import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/groups_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../auth/providers/auth_provider.dart';
import '../../contacts/view/contacts_screen.dart';
import '../../conversation/view/chat_media_screen.dart';
import '../../conversation/view/starred_messages_screen.dart';
import '../../presence/presence.dart';
import '../providers/groups_provider.dart';
import 'member_picker_screen.dart';

/// A group's name, photo, settings and members (MOBILE_INTEGRATION §10).
/// Admins change them; anyone can leave; the creator can delete it.
class GroupInfoScreen extends ConsumerStatefulWidget {
  final String groupId;

  /// "Show in chat" for its media: back to the group's chat, at the
  /// message. Not offered without it.
  final ValueChanged<String>? onShowInChat;

  const GroupInfoScreen({super.key, required this.groupId, this.onShowInChat});

  @override
  ConsumerState<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends ConsumerState<GroupInfoScreen> {
  bool _busy = false;

  GroupActions get _actions => ref.read(groupActionsProvider);

  /// Runs a change, showing the server's reason if it's refused.
  Future<bool> _run(Future<void> Function() change) async {
    setState(() => _busy = true);
    try {
      await change();
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename(GroupInfo group) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(name: group.name),
    );
    if (name == null || name.isEmpty || name == group.name) return;
    await _run(() => _actions.rename(group.id, name));
  }

  Future<void> _changePhoto(GroupInfo group) async {
    final file = await ref
        .read(authProvider.notifier)
        .keepUnlockedWhile(
          () => ImagePicker().pickImage(
            source: ImageSource.gallery,
            imageQuality: 85,
            maxWidth: 1024,
            maxHeight: 1024,
          ),
        );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (bytes.length > 5 * 1024 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Group photos can be up to 5 MB.')),
        );
      }
      return;
    }
    await _run(() => _actions.setAvatar(group.id, bytes, name: file.name));
  }

  Future<void> _addMembers(GroupInfo group) async {
    final picked = await Navigator.of(context).push<List<User>>(
      MaterialPageRoute(
        builder: (_) => MemberPickerScreen(
          title: 'Add members',
          exclude: {for (final m in group.members) m.user.id},
        ),
      ),
    );
    if (picked == null || picked.isEmpty) return;
    await _run(
      () => _actions.addMembers(group.id, [for (final u in picked) u.id]),
    );
  }

  Future<void> _memberMenu(
    GroupInfo group,
    ChatMember member,
    bool iAmAdmin,
  ) async {
    final name = member.user.name;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline_rounded),
              title: Text('Message $name'),
              onTap: () => Navigator.of(context).pop('message'),
            ),
            if (iAmAdmin)
              ListTile(
                leading: Icon(
                  member.isAdmin
                      ? Icons.remove_moderator_outlined
                      : Icons.add_moderator_outlined,
                ),
                title: Text(
                  member.isAdmin ? 'Dismiss as admin' : 'Make group admin',
                ),
                onTap: () => Navigator.of(
                  context,
                ).pop(member.isAdmin ? 'dismiss' : 'promote'),
              ),
            if (iAmAdmin)
              ListTile(
                leading: Icon(
                  Icons.person_remove_outlined,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  'Remove $name',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () => Navigator.of(context).pop('remove'),
              ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'message':
        await openChatWith(context, ref, member.user);
      case 'promote':
        await _run(() => _actions.makeAdmin(group.id, member.user.id));
      case 'dismiss':
        await _run(() => _actions.dismissAdmin(group.id, member.user.id));
      case 'remove':
        if (await _confirm(
          'Remove $name?',
          '$name will no longer get messages from this group.',
          'Remove',
        )) {
          await _run(() => _actions.removeMember(group.id, member.user.id));
        }
    }
  }

  Future<void> _leave(GroupInfo group) async {
    if (!await _confirm(
      'Exit "${group.name}"?',
      "You won't get messages from this group any more.",
      'Exit',
    )) {
      return;
    }
    if (await _run(() => _actions.leave(group.id)) && mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  Future<void> _delete(GroupInfo group) async {
    if (!await _confirm(
      'Delete "${group.name}"?',
      'The group and all its messages will be deleted for everyone.',
      'Delete',
    )) {
      return;
    }
    if (await _run(() => _actions.delete(group.id)) && mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  Future<bool> _confirm(String title, String message, String confirm) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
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
              child: Text(confirm),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final group = ref.watch(groupProvider(widget.groupId));
    final myId = ref.watch(authProvider.select((a) => a.value?.user.id));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Group info'),
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: group.when(
        skipLoadingOnRefresh: true,
        skipLoadingOnReload: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(e.toString(), textAlign: TextAlign.center),
                TextButton(
                  onPressed: () =>
                      ref.invalidate(groupProvider(widget.groupId)),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
        data: (group) => _info(group, myId),
      ),
    );
  }

  Widget _info(GroupInfo group, String? myId) {
    final me = myId == null ? null : group.member(myId);
    final iAmAdmin = me?.isAdmin ?? false;
    final iCreated = group.createdBy != null && group.createdBy == myId;
    final members = [...group.members]
      ..sort((a, b) {
        if (a.user.id == myId) return -1;
        if (b.user.id == myId) return 1;
        if (a.isAdmin != b.isAdmin) return a.isAdmin ? -1 : 1;
        return a.user.name.toLowerCase().compareTo(b.user.name.toLowerCase());
      });
    final error = Theme.of(context).colorScheme.error;

    return RefreshIndicator(
      onRefresh: () => ref.refresh(groupProvider(widget.groupId).future),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SizedBox(height: 20),
          Center(
            child: Stack(
              children: [
                Avatar(
                  user: group.asUser,
                  size: 104,
                  showOnline: false,
                  previewOnTap: true,
                  group: true,
                ),
                if (iAmAdmin)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      onTap: _busy ? null : () => _changePhoto(group),
                      child: CircleAvatar(
                        radius: 16,
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        child: const Icon(
                          Icons.camera_alt_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  group.name,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              if (iAmAdmin)
                IconButton(
                  tooltip: 'Rename',
                  onPressed: _busy ? null : () => _rename(group),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                ),
            ],
          ),
          Text(
            'Group · ${group.members.length} members',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.subtext),
          ),
          const SizedBox(height: 12),
          if (iAmAdmin)
            SwitchListTile(
              secondary: const Icon(Icons.campaign_outlined),
              title: const Text('Only admins can send messages'),
              value: group.adminOnlyMessaging,
              onChanged: _busy
                  ? null
                  : (value) => _run(
                      () => _actions.setAdminOnlyMessaging(group.id, value),
                    ),
            )
          else if (group.adminOnlyMessaging)
            const ListTile(
              leading: Icon(Icons.campaign_outlined),
              title: Text('Only admins can send messages'),
            ),
          const Divider(),
          // A group's chat is its id (MOBILE_INTEGRATION §10).
          ChatMediaSection(
            chatId: group.id,
            peer: group.asUser,
            members: [for (final member in group.members) member.user],
            onShowInChat: widget.onShowInChat,
          ),
          StarredMessagesTile(
            chatId: group.id,
            onShowInChat: widget.onShowInChat,
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: Text(
              '${group.members.length} MEMBERS',
              style: TextStyle(
                color: context.subtext,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
          ),
          if (iAmAdmin)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: Theme.of(context).colorScheme.primary,
                child: const Icon(
                  Icons.person_add_rounded,
                  color: Colors.white,
                ),
              ),
              title: const Text('Add members'),
              onTap: _busy ? null : () => _addMembers(group),
            ),
          for (final member in members)
            ListTile(
              leading: member.user.id == myId
                  ? Avatar(
                      user: member.user,
                      size: 40,
                      showOnline: false,
                      previewOnTap: true,
                    )
                  : PresenceAvatar(
                      user: member.user,
                      size: 40,
                      previewOnTap: true,
                    ),
              title: Text(member.user.id == myId ? 'You' : member.user.name),
              subtitle: _MemberStatus(
                user: member.user,
                isMe: member.user.id == myId,
              ),
              trailing: member.isAdmin
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Admin',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    )
                  : null,
              onTap: member.user.id == myId || _busy
                  ? null
                  : () => _memberMenu(group, member, iAmAdmin),
            ),
          const Divider(),
          ListTile(
            leading: Icon(Icons.logout_rounded, color: error),
            title: Text('Exit group', style: TextStyle(color: error)),
            onTap: _busy ? null : () => _leave(group),
          ),
          if (iCreated)
            ListTile(
              leading: Icon(Icons.delete_forever_outlined, color: error),
              title: Text('Delete group', style: TextStyle(color: error)),
              onTap: _busy ? null : () => _delete(group),
            ),
        ],
      ),
    );
  }
}

/// Pops with the new name, or `null` on Cancel. It owns its text box's
/// controller: the dialog is still on screen while it animates away, so
/// the controller must outlive the `showDialog` call.
class _RenameDialog extends StatefulWidget {
  final String name;

  const _RenameDialog({required this.name});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Group name'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: GroupsRepository.maxNameLength,
      textCapitalization: TextCapitalization.sentences,
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      TextButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}

/// Under a member's name: "online" while they are, or their about text,
/// else their number.
class _MemberStatus extends ConsumerWidget {
  final User user;
  final bool isMe;

  const _MemberStatus({required this.user, required this.isMe});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isMe && isOnlineNow(ref, user)) {
      return Row(
        children: [
          const Text(
            'online',
            style: TextStyle(
              color: AppColors.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
          OnlineOnIcons(onlineOnNow(ref, user), size: 16),
        ],
      );
    }
    final about = user.about?.trim() ?? '';
    return Text(
      about.isNotEmpty ? about : user.id,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
