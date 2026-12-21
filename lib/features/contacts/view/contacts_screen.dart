import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/chat_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../auth/providers/auth_provider.dart';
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
  final _search = TextEditingController();

  /// Let go of when the user taps anywhere else, e.g. a contact, so the
  /// keyboard doesn't come back when their chat is closed.
  final _searchFocus = FocusNode();

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final contacts = ref.watch(contactsProvider);

    final body = contacts.when(
      data: (result) => switch (result) {
        ContactsDenied() =>
          _byNumber() ??
              _Message(
                icon: Icons.contacts_outlined,
                title: 'Find your friends',
                message:
                    'Allow ChatWBee to read your contacts to see who is on '
                    'ChatWBee. Only phone numbers are checked. You can also '
                    'type a phone number above.',
                action: 'Allow access',
                onAction: () => ref.invalidate(contactsProvider),
              ),
        ContactsFound(contacts: final list) when list.isEmpty =>
          _byNumber() ??
              _Message(
                icon: Icons.person_search_outlined,
                title: 'No contacts on ChatWBee yet',
                message:
                    'Invite your friends to ChatWBee to chat with them here, '
                    'or type a phone number above.',
                action: 'Refresh',
                onAction: () => ref.invalidate(contactsProvider),
              ),
        ContactsFound(contacts: final list) => _list(list),
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) =>
          _byNumber() ??
          _Message(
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
            _searchBar(),
            if (_search.text.isEmpty)
              ListTile(
                contentPadding: _tilePadding,
                leading: CircleAvatar(
                  radius: 24,
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  child: const Icon(
                    Icons.group_add_rounded,
                    color: Colors.white,
                  ),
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
          _searchBar(),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: TextField(
        controller: _search,
        focusNode: _searchFocus,
        onTapOutside: (_) => _searchFocus.unfocus(),
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: 'Search name or phone number',
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: () => setState(_search.clear),
                  icon: const Icon(Icons.close_rounded),
                ),
        ),
      ),
    );
  }

  /// Who has the number in the search, which isn't a contact's. Null if
  /// it's not a whole number.
  Widget? _byNumber() {
    final number = numberIn(_search.text);
    if (number == null || !isWholeNumber(number)) return null;
    return _NumberResult(number: number, replace: widget.asPage);
  }

  Widget _list(List<ContactMatch> all) {
    final query = _search.text.trim().toLowerCase();
    final number = numberIn(query);
    final inId = number == null ? query : numberDigits(number);
    final list = [
      for (final contact in all)
        if (contact.displayName.toLowerCase().contains(query) ||
            contact.user.id.contains(inId))
          contact,
    ];
    if (list.isEmpty) {
      return _byNumber() ??
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 24, 32, 0),
            child: Text(
              'No contacts found. To message someone who isn\'t in your '
              'contacts, type their whole phone number.',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.subtext, height: 1.4),
            ),
          );
    }
    return RefreshIndicator(
      onRefresh: () => ref.refresh(contactsProvider.future),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 32),
        itemCount: list.length,
        itemBuilder: (context, i) {
          final user = list[i].user.copyWith(name: list[i].displayName);
          final about = user.about?.trim() ?? '';
          return _Person(
            user: user,
            subtitle: about.isEmpty ? user.id : about,
            replace: widget.asPage,
          );
        },
      ),
    );
  }
}

const _tilePadding = EdgeInsets.symmetric(horizontal: 20, vertical: 4);

/// Someone on ChatWBee. Tap to chat with them, with [replace] in place of
/// this screen.
class _Person extends ConsumerWidget {
  final User user;
  final String subtitle;
  final bool replace;

  const _Person({
    required this.user,
    required this.subtitle,
    required this.replace,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      contentPadding: _tilePadding,
      leading: Avatar(user: user, size: 48, previewOnTap: true),
      title: Text(user.name),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: () => openChatWith(context, ref, user, replace: replace),
    );
  }
}

/// Who has [number], which isn't in the user's contacts (MOBILE_INTEGRATION
/// §6 "Contact discovery"), as on WhatsApp.
class _NumberResult extends ConsumerWidget {
  final String number;
  final bool replace;

  const _NumberResult({required this.number, required this.replace});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final myId = ref.watch(authProvider.select((a) => a.value?.user.id));
    // The server leaves the user out, as if they weren't on ChatWBee.
    if (myId?.endsWith(numberDigits(number)) ?? false) {
      return _note(
        context,
        icon: const Icon(Icons.person_outline_rounded),
        text: 'This is your own number.',
      );
    }
    final found = ref.watch(numberLookupProvider(number));
    return switch (found) {
      AsyncValue(isLoading: true) => _note(
        context,
        icon: const SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        text: 'Looking for this number…',
      ),
      AsyncData(value: final user?) => ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
            child: Text(
              'ON CHATWBEE',
              style: TextStyle(
                color: context.subtext,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
          ),
          _Person(user: user, subtitle: formatPhone(user.id), replace: replace),
        ],
      ),
      AsyncData() => _note(
        context,
        icon: const Icon(Icons.person_off_outlined),
        text:
            "This number isn't on ChatWBee. Check it, with the country code "
            'if it\'s from another country.',
      ),
      _ => _note(
        context,
        icon: const Icon(Icons.refresh_rounded),
        text: "Couldn't check this number. Tap to try again.",
        onTap: () => ref.invalidate(numberLookupProvider(number)),
      ),
    };
  }

  Widget _note(
    BuildContext context, {
    required Widget icon,
    required String text,
    VoidCallback? onTap,
  }) {
    return ListView(
      children: [
        ListTile(
          contentPadding: _tilePadding,
          leading: CircleAvatar(
            radius: 24,
            backgroundColor: context.subtext.withValues(alpha: 0.12),
            foregroundColor: context.subtext,
            child: icon,
          ),
          title: Text(formatPhone(number)),
          subtitle: Text(text),
          onTap: onTap,
        ),
      ],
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
