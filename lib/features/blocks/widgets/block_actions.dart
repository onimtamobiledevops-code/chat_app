import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../chats/widgets/chat_actions.dart';
import '../providers/blocks_provider.dart';

/// Asks, then blocks [user] (MOBILE_INTEGRATION §6 "Blocking"). Whether
/// they were blocked. [inChat]: their chat is on screen and shows it itself,
/// where a snack bar would cover "Unblock" or the text box.
Future<bool> blockAsked(
  BuildContext context,
  WidgetRef ref,
  User user, {
  bool inChat = false,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final blocks = ref.read(blockedUsersProvider.notifier);
  final yes = await confirmDanger(
    context,
    title: 'Block ${user.name}?',
    message:
        "You won't be able to message or call each other one-to-one. Groups "
        "you're both in aren't affected. The chat leaves your list until you "
        'unblock them in Settings → Blocked users.',
    action: 'Block',
  );
  if (!yes) return false;
  return _run(
    messenger,
    () => blocks.block(user),
    done: inChat ? null : '${user.name} blocked',
  );
}

/// Unblocks [user], which brings their chat back. Whether it worked.
/// [inChat]: see [blockAsked].
Future<bool> unblockUser(
  BuildContext context,
  WidgetRef ref,
  User user, {
  bool inChat = false,
}) => _run(
  ScaffoldMessenger.of(context),
  () => ref.read(blockedUsersProvider.notifier).unblock(user),
  done: inChat ? null : '${user.name} unblocked',
);

Future<bool> _run(
  ScaffoldMessengerState messenger,
  Future<void> Function() action, {
  required String? done,
}) async {
  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  try {
    await action();
    done == null ? messenger.hideCurrentSnackBar() : say(done);
    return true;
  } catch (e) {
    say('$e');
    return false;
  }
}

/// "Unblock", off while the server is being asked.
class UnblockButton extends ConsumerStatefulWidget {
  final User user;

  /// See [blockAsked].
  final bool inChat;

  const UnblockButton(this.user, {super.key, this.inChat = false});

  @override
  ConsumerState<UnblockButton> createState() => _UnblockButtonState();
}

class _UnblockButtonState extends ConsumerState<UnblockButton> {
  bool _busy = false;

  Future<void> _unblock() async {
    setState(() => _busy = true);
    await unblockUser(context, ref, widget.user, inChat: widget.inChat);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: _busy ? null : _unblock,
    child: const Text('Unblock'),
  );
}

/// In place of the text box, in a chat with someone the user blocked.
class BlockedNotice extends StatelessWidget {
  final User user;

  const BlockedNotice(this.user, {super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: context.surface,
    padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
    child: SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'You blocked ${user.name}.',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.subtext),
          ),
          UnblockButton(user, inChat: true),
        ],
      ),
    ),
  );
}
