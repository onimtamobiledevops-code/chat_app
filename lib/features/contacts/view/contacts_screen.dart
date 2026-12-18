import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../conversation/view/chat_screen.dart';
import '../../groups/view/new_group_screen.dart';
import '../providers/contacts_provider.dart';

/// Opens the 1:1 chat with [user], creating it if needed.
Future<void> openChatWith(
  BuildContext context,
  WidgetRef ref,
  User user, {
  bool replace = false,
}) async {
  try {
    final chatId = await ref.read(chatRepositoryProvider).openChat(user.id);
    if (!context.mounted) return;
    final route = MaterialPageRoute<void>(
      builder: (_) => ChatScreen(chatId: chatId, peer: user),
    );
    final navigator = Navigator.of(context);
    replace ? navigator.pushReplacement(route) : navigator.push(route);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }
}

/// People from the address book who are on ChatWBee. A tab on the home
/// screen, or a page ([asPage]) for starting a new chat.
class ContactsScreen extends ConsumerStatefulWidget {
  final bool asPage;

  const ContactsScreen({super.key, this.asPage = false});

  @override
  ConsumerState<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends ConsumerState<ContactsScreen> {
  String _query = '';

  /// Let go of when the user taps anywhere else, e.g. a contact, so the
  /// keyboard doesn't come back when their chat is closed.
  final _searchFocus = FocusNode();

  @override
  void dispose() {
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final contacts = ref.watch(contactsProvider);

    final body = contacts.when(
      data: (result) => switch (result) {
        ContactsDenied() => _Message(
          icon: Icons.contacts_outlined,
          title: 'Find your friends',
          message:
              'Allow ChatWBee to read your contacts to see who is on '
              'ChatWBee. Only phone numbers are checked.',
          action: 'Allow access',
          onAction: () => ref.invalidate(contactsProvider),
        ),
        ContactsFound(contacts: final list) when list.isEmpty => _Message(
          icon: Icons.person_search_outlined,
          title: 'No contacts on ChatWBee yet',
          message: 'Invite your friends to ChatWBee to chat with them here.',
          action: 'Refresh',
          onAction: () => ref.invalidate(contactsProvider),
        ),
        ContactsFound(contacts: final list) => _list(list),
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _Message(
        icon: Icons.error_outline_rounded,
        title: "Couldn't load contacts",
        message: e.toString(),
        action: 'Try again',
        onAction: () => ref.invalidate(contactsProvider),
      ),
    );

    if (widget.asPage) {
      return Scaffold(
        appBar: AppBar(title: const Text('New chat')),
        body: Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 4,
              ),
              leading: CircleAvatar(
                radius: 24,
                backgroundColor: Theme.of(context).colorScheme.primary,
                child: const Icon(Icons.group_add_rounded, color: Colors.white),
              ),
              title: const Text('New group'),
              onTap: () => startNewGroup(context),
            ),
            Expanded(child: body),
          ],
        ),
      );
    }
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text(
              'Contacts',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _list(List<ContactMatch> all) {
    final query = _query.toLowerCase();
    final list = [
      for (final contact in all)
        if (contact.displayName.toLowerCase().contains(query) ||
            contact.user.id.contains(query))
          contact,
    ];
    return RefreshIndicator(
      onRefresh: () => ref.refresh(contactsProvider.future),
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 32),
        itemCount: list.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: TextField(
                focusNode: _searchFocus,
                onTapOutside: (_) => _searchFocus.unfocus(),
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(
                  hintText: 'Search contacts',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
              ),
            );
          }
          final contact = list[i - 1];
          final about = contact.user.about?.trim() ?? '';
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 4,
            ),
            leading: Avatar(
              user: contact.user.copyWith(name: contact.displayName),
              size: 48,
              previewOnTap: true,
            ),
            title: Text(contact.displayName),
            subtitle: Text(
              about.isEmpty ? contact.user.id : about,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => openChatWith(
              context,
              ref,
              contact.user.copyWith(name: contact.displayName),
              replace: widget.asPage,
            ),
          );
        },
      ),
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String action;
  final VoidCallback onAction;

  const _Message({
    required this.icon,
    required this.title,
    required this.message,
    required this.action,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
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
            const SizedBox(height: 16),
            FilledButton(onPressed: onAction, child: Text(action)),
          ],
        ),
      ),
    );
  }
}
