import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../../data/repositories/e2ee_repository.dart';
import '../../../data/repositories/groups_repository.dart';
import '../../chats/providers/chats_provider.dart';

/// A group's details and members, for its info screen.
final groupProvider = FutureProvider.autoDispose.family<GroupInfo, String>(
  (ref, groupId) => ref.watch(groupsRepositoryProvider).details(groupId),
);

/// Group changes (MOBILE_INTEGRATION §10). After each one the group, the
/// chat list and, when members change, the devices messages are encrypted
/// for are read again.
class GroupActions {
  GroupActions(this._ref);

  final Ref _ref;

  GroupsRepository get _groups => _ref.read(groupsRepositoryProvider);

  /// Returns the new group's id.
  Future<String> create({
    required String name,
    required List<String> members,
    Uint8List? avatar,
    String? avatarName,
  }) async {
    final id = await _groups.create(
      name: name,
      members: members,
      avatar: avatar,
      avatarName: avatarName,
    );
    await _ref.read(chatsProvider.notifier).refresh();
    return id;
  }

  Future<void> rename(String groupId, String name) =>
      _after(groupId, _groups.updateSettings(groupId, name: name));

  Future<void> setAdminOnlyMessaging(String groupId, bool adminOnly) => _after(
    groupId,
    _groups.updateSettings(groupId, adminOnlyMessaging: adminOnly),
  );

  Future<void> setAvatar(String groupId, Uint8List bytes, {String? name}) =>
      _after(groupId, _groups.uploadAvatar(groupId, bytes, fileName: name));

  Future<void> addMembers(String groupId, List<String> members) => _after(
    groupId,
    _groups.addMembers(groupId, members),
    membersChanged: true,
  );

  Future<void> removeMember(String groupId, String userId) => _after(
    groupId,
    _groups.removeMember(groupId, userId),
    membersChanged: true,
  );

  Future<void> makeAdmin(String groupId, String userId) =>
      _after(groupId, _groups.makeAdmin(groupId, userId));

  Future<void> dismissAdmin(String groupId, String userId) =>
      _after(groupId, _groups.dismissAdmin(groupId, userId));

  /// The group leaves the chat list.
  Future<void> leave(String groupId) async {
    await _groups.leave(groupId);
    _ref.read(chatsProvider.notifier).remove(groupId);
    _ref.read(e2eeRepositoryProvider).forgetChatDevices();
  }

  /// Creator only: deletes it for everyone.
  Future<void> delete(String groupId) async {
    await _groups.delete(groupId);
    _ref.read(chatsProvider.notifier).remove(groupId);
  }

  Future<void> _after(
    String groupId,
    Future<Object?> change, {
    bool membersChanged = false,
  }) async {
    await change;
    if (membersChanged) _ref.read(e2eeRepositoryProvider).forgetChatDevices();
    _ref.invalidate(groupProvider(groupId));
    await _ref.read(chatsProvider.notifier).refresh();
  }
}

final groupActionsProvider = Provider<GroupActions>(GroupActions.new);
