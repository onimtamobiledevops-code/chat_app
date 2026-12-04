import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/groups_repository.dart';
import '../../../shared/widgets/avatar.dart';
import '../../auth/providers/auth_provider.dart';
import '../../conversation/view/chat_screen.dart';
import '../providers/groups_provider.dart';
import 'member_picker_screen.dart';

/// Starts a new group: pick members, then name it.
void startNewGroup(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MemberPickerScreen(
        title: 'New group',
        doneLabel: 'Next',
        onDone: (context, members) => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => NewGroupScreen(members: members),
          ),
        ),
      ),
    ),
  );
}

/// The group's name and photo, then creates it (MOBILE_INTEGRATION §10)
/// and opens its chat.
class NewGroupScreen extends ConsumerStatefulWidget {
  final List<User> members;

  const NewGroupScreen({super.key, required this.members});

  @override
  ConsumerState<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends ConsumerState<NewGroupScreen> {
  final _name = TextEditingController();
  Uint8List? _photo;
  String? _photoName;
  bool _creating = false;

  static const _maxPhotoBytes = 5 * 1024 * 1024;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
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
    if (!mounted) return;
    if (bytes.length > _maxPhotoBytes) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Group photos can be up to 5 MB.')),
      );
      return;
    }
    setState(() {
      _photo = bytes;
      _photoName = file.name;
    });
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    setState(() => _creating = true);
    try {
      final groupId = await ref
          .read(groupActionsProvider)
          .create(
            name: name,
            members: [for (final member in widget.members) member.id],
            avatar: _photo,
            avatarName: _photoName,
          );
      if (!mounted) return;
      final navigator = Navigator.of(context);
      navigator.popUntil((route) => route.isFirst);
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
            chatId: groupId,
            peer: User(id: groupId, name: name, photoBytes: _photo),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _creating = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Scaffold(
      appBar: AppBar(title: const Text('New group')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _creating || _name.text.trim().isEmpty ? null : _create,
        icon: _creating
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            : const Icon(Icons.check_rounded),
        label: const Text('Create'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: _creating ? null : _pickPhoto,
                child: CircleAvatar(
                  radius: 32,
                  backgroundColor: primary.withValues(alpha: 0.15),
                  backgroundImage: _photo == null ? null : MemoryImage(_photo!),
                  child: _photo == null
                      ? Icon(Icons.add_a_photo_outlined, color: primary)
                      : null,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: TextField(
                  controller: _name,
                  autofocus: true,
                  enabled: !_creating,
                  maxLength: GroupsRepository.maxNameLength,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _create(),
                  decoration: const InputDecoration(hintText: 'Group name'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            'MEMBERS: ${widget.members.length}',
            style: TextStyle(
              color: context.subtext,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 8),
          for (final member in widget.members)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Avatar(user: member, size: 40, showOnline: false),
              title: Text(member.name),
              subtitle: Text(member.id),
            ),
        ],
      ),
    );
  }
}
