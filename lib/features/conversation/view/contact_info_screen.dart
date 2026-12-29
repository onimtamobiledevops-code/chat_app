import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/call_models.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/calls_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../auth/providers/auth_provider.dart';
import '../../blocks/providers/blocks_provider.dart';
import '../../blocks/widgets/block_actions.dart';
import '../../calls/view/call_overlay.dart';
import '../../chats/providers/chats_provider.dart';
import '../../chats/widgets/chat_actions.dart';
import '../../chats/widgets/mute_dialog.dart';
import '../providers/conversation_provider.dart';
import 'chat_media_screen.dart';
import 'chat_screen.dart';
import 'disappearing_messages_screen.dart';
import 'starred_messages_screen.dart';

/// What the chat does once its contact info is closed.
enum ContactInfoResult {
  /// "Search" was tapped: search the chat.
  search,
}

/// The other person in a one-to-one chat, as WhatsApp's "Contact info":
/// their photo, name and number, buttons to call them or search the chat,
/// their about, the chat's photos, its settings, groups in common, and
/// blocking or deleting the chat. Opened from the chat's header.
class ContactInfoScreen extends ConsumerWidget {
  final String chatId;

  /// Who it's with, as the chat's header shows them; the chat list's,
  /// newer, once it has the chat.
  final User user;

  /// "Show in chat" for its media: back to the chat, at the message.
  final ValueChanged<String>? onShowInChat;

  const ContactInfoScreen({
    super.key,
    required this.chatId,
    required this.user,
    this.onShowInChat,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ref.watch(chatByIdProvider(chatId));
    final user = chat?.user ?? this.user;
    final myId = ref.watch(authProvider.select((a) => a.value?.user.id));
    // As the chat works it out: blocked, it's no longer on the list.
    final blocked =
        chat?.isBlocked ??
        ref
            .watch(blockedUsersProvider)
            .value
            ?.any((blocked) => blocked.id == user.id) ??
        false;
    final canCall =
        !blocked &&
        (chat?.canSend ?? true) &&
        ref.watch(callingAvailableProvider);
    final favourite = chat?.isFavourite ?? false;
    final inCommon = [
      for (final group in ref.watch(chatsProvider).value ?? const <Chat>[])
        if (group.isGroup &&
            !group.isSystem &&
            group.members.any((member) => member.user.id == user.id))
          group,
    ];
    final number = formatPhone(user.id);
    final named = user.name.isNotEmpty && user.name != user.id;
    final about = user.about?.trim() ?? '';
    final danger = Theme.of(context).colorScheme.error;

    void call(CallType type) => placeCall(
      context,
      ref,
      chatId: chatId,
      peer: user,
      isGroup: false,
      type: type,
    );

    Future<void> setFavourite() async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await ref.read(chatsProvider.notifier).setFavourite(chatId, !favourite);
      } on Object catch (e) {
        debugPrint('Favourite not saved: $e');
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                favourite
                    ? "Couldn't remove it from your favourites. Try again."
                    : "Couldn't add it to your favourites. Try again.",
              ),
            ),
          );
      }
    }

    Future<void> delete(Chat chat) async {
      if (await deleteChatAsked(context, ref, chat) && context.mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }

    return Scaffold(
      appBar: AppBar(backgroundColor: context.surface),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _Section(
            first: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
              child: Column(
                children: [
                  Hero(
                    tag: 'avatar-${user.id}',
                    child: Avatar(
                      user: user,
                      size: 120,
                      showOnline: false,
                      previewOnTap: true,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    named ? user.name : number,
                    key: const ValueKey('contact-name'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  if (named) ...[
                    const SizedBox(height: 4),
                    Text(
                      number,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 16, color: context.subtext),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      for (final (index, button) in [
                        _ActionButton(
                          icon: Icons.call_outlined,
                          label: 'Audio',
                          onTap: canCall ? () => call(CallType.audio) : null,
                        ),
                        _ActionButton(
                          icon: Icons.videocam_outlined,
                          label: 'Video',
                          onTap: canCall ? () => call(CallType.video) : null,
                        ),
                        _ActionButton(
                          icon: Icons.search_rounded,
                          label: 'Search',
                          onTap: () => Navigator.of(
                            context,
                          ).pop(ContactInfoResult.search),
                        ),
                      ].indexed) ...[
                        if (index > 0) const SizedBox(width: 10),
                        Expanded(child: button),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (about.isNotEmpty)
            _Section(
              child: ListTile(
                title: Text(about),
                subtitle: const Text('About'),
              ),
            ),
          _Section(
            child: Column(
              children: [
                ChatMediaSection(
                  chatId: chatId,
                  peer: user,
                  onShowInChat: onShowInChat,
                ),
                StarredMessagesTile(chatId: chatId, onShowInChat: onShowInChat),
              ],
            ),
          ),
          _Section(
            child: Column(
              children: [
                if (chat != null)
                  SwitchListTile(
                    secondary: const Icon(Icons.notifications_none_rounded),
                    title: const Text('Mute notifications'),
                    subtitle: chat.isMuted ? Text(muteLabel(chat)) : null,
                    value: chat.isMuted,
                    onChanged: (_) => toggleMute(context, ref, chat),
                  ),
                if (chat != null)
                  ListTile(
                    leading: Icon(
                      favourite
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                    ),
                    title: Text(
                      favourite
                          ? 'Remove from favourites'
                          : 'Add to favourites',
                    ),
                    onTap: setFavourite,
                  ),
                if (chat != null && !chat.isSystem && !blocked)
                  DisappearingMessagesTile(chat: chat),
                const ListTile(
                  leading: Icon(Icons.lock_outline_rounded),
                  title: Text('Encryption'),
                  subtitle: Text(
                    'Messages and calls are end-to-end encrypted.',
                  ),
                ),
              ],
            ),
          ),
          if (inCommon.isNotEmpty)
            _Section(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                    child: Text(
                      inCommon.length == 1
                          ? '1 group in common'
                          : '${inCommon.length} groups in common',
                      style: TextStyle(color: context.subtext),
                    ),
                  ),
                  for (final group in inCommon)
                    ListTile(
                      leading: Avatar(
                        user: group.user,
                        size: 42,
                        showOnline: false,
                        group: true,
                      ),
                      title: Text(group.user.name),
                      subtitle: Text(
                        [
                          for (final member in group.members)
                            member.user.id == myId ? 'You' : member.user.name,
                        ].join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              ChatScreen(chatId: group.id, peer: group.user),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (user.id != myId)
            _Section(
              child: Column(
                children: [
                  ListTile(
                    leading: Icon(Icons.block_rounded, color: danger),
                    title: Text(
                      blocked ? 'Unblock ${user.name}' : 'Block ${user.name}',
                      style: TextStyle(color: danger),
                    ),
                    onTap: () => blocked
                        ? unblockUser(context, ref, user)
                        : blockAsked(context, ref, user),
                  ),
                  if (chat != null && chat.canDelete)
                    ListTile(
                      leading: Icon(
                        Icons.delete_outline_rounded,
                        color: danger,
                      ),
                      title: Text(
                        'Delete chat',
                        style: TextStyle(color: danger),
                      ),
                      onTap: () => delete(chat),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One part of the screen, on the surface colour, apart from the next as
/// on WhatsApp.
class _Section extends StatelessWidget {
  final Widget child;
  final bool first;

  const _Section({required this.child, this.first = false});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: first ? 0 : 10),
    child: Material(color: context.surface, child: child),
  );
}

/// "Audio", "Video" or "Search" under the name, as on WhatsApp. Greyed
/// out without [onTap].
class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _ActionButton({required this.icon, required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? context.subtext.withValues(alpha: 0.5)
        : Theme.of(context).colorScheme.primary;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
    );
    return Material(
      color: Colors.transparent,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            children: [
              Icon(icon, color: color),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  color: onTap == null ? color : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
