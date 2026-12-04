import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../shared/widgets/avatar.dart';
import '../../contacts/providers/contacts_provider.dart';

/// Picks people from the address book who are on ChatWBee: for a new
/// group, or to add to one. Pops with them, or calls [onDone] instead.
class MemberPickerScreen extends ConsumerStatefulWidget {
  final String title;
  final String doneLabel;

  /// Already in the group: shown but can't be picked.
  final Set<String> exclude;

  /// Instead of popping, e.g. to go on to the group's name.
  final void Function(BuildContext context, List<User> picked)? onDone;

  const MemberPickerScreen({
    super.key,
    required this.title,
    this.doneLabel = 'Add',
    this.exclude = const {},
    this.onDone,
  });

  @override
  ConsumerState<MemberPickerScreen> createState() => _MemberPickerScreenState();
}

class _MemberPickerScreenState extends ConsumerState<MemberPickerScreen> {
  final _picked = <String, User>{};
  String _query = '';

  void _done() {
    final picked = _picked.values.toList();
    final onDone = widget.onDone;
    if (onDone != null) {
      onDone(context, picked);
    } else {
      Navigator.of(context).pop(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contacts = ref.watch(contactsProvider);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title),
            Text(
              _picked.isEmpty ? 'Choose people' : '${_picked.length} selected',
              style: TextStyle(fontSize: 12, color: context.subtext),
            ),
          ],
        ),
      ),
      floatingActionButton: _picked.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _done,
              icon: const Icon(Icons.arrow_forward_rounded),
              label: Text(widget.doneLabel),
            ),
      body: contacts.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _Message(
          text: e.toString(),
          action: 'Try again',
          onAction: () => ref.invalidate(contactsProvider),
        ),
        data: (result) => switch (result) {
          ContactsDenied() => _Message(
            text:
                'Allow ChatWBee to read your contacts to choose people '
                'for the group.',
            action: 'Allow access',
            onAction: () => ref.invalidate(contactsProvider),
          ),
          ContactsFound(:final contacts) => _list(contacts),
        },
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
    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        if (_picked.isNotEmpty)
          SizedBox(
            height: 92,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                for (final user in _picked.values)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => setState(() => _picked.remove(user.id)),
                      child: Column(
                        children: [
                          Badge(
                            label: const Icon(
                              Icons.close,
                              size: 10,
                              color: Colors.white,
                            ),
                            child: Avatar(
                              user: user,
                              size: 48,
                              showOnline: false,
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            width: 60,
                            child: Text(
                              user.name.split(' ').first,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            onChanged: (value) => setState(() => _query = value),
            decoration: const InputDecoration(
              hintText: 'Search contacts',
              prefixIcon: Icon(Icons.search_rounded),
            ),
          ),
        ),
        if (all.isEmpty)
          const _Message(text: 'None of your contacts are on ChatWBee yet.'),
        for (final contact in list)
          _tile(contact.user.copyWith(name: contact.displayName)),
      ],
    );
  }

  Widget _tile(User user) {
    final inGroup = widget.exclude.contains(user.id);
    final picked = _picked.containsKey(user.id);
    return CheckboxListTile(
      value: inGroup || picked,
      onChanged: inGroup
          ? null
          : (_) => setState(
              () => picked ? _picked.remove(user.id) : _picked[user.id] = user,
            ),
      secondary: Avatar(user: user, size: 44, showOnline: false),
      title: Text(user.name),
      subtitle: Text(
        inGroup ? 'Already in the group' : user.about ?? user.id,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

class _Message extends StatelessWidget {
  final String text;
  final String? action;
  final VoidCallback? onAction;

  const _Message({required this.text, this.action, this.onAction});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.subtext),
        ),
        if (action != null) ...[
          const SizedBox(height: 12),
          FilledButton(onPressed: onAction, child: Text(action!)),
        ],
      ],
    ),
  );
}
