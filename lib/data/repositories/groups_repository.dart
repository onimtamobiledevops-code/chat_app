import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';

/// Some of the numbers for a new group aren't on ChatWBee.
class UnregisteredMembersException implements Exception {
  final List<String> numbers;

  const UnregisteredMembersException(this.numbers);

  @override
  String toString() =>
      "${numbers.join(', ')} ${numbers.length == 1 ? "isn't" : "aren't"} on "
      'ChatWBee yet.';
}

/// Groups (MOBILE_INTEGRATION §10). A group's messages use the chat
/// endpoints: its `chatId` is its `groupId`.
class GroupsRepository {
  GroupsRepository(this._api);

  final ApiClient _api;

  static const maxNameLength = 100;

  /// Creates a group with the signed-in user as its admin. Returns its id.
  Future<String> create({
    required String name,
    required List<String> members,
    Uint8List? avatar,
    String? avatarName,
  }) async {
    try {
      final body = await _api.postMultipart(
        '/groups/create',
        fields: {'name': name.trim(), 'members': jsonEncode(members)},
        files: [if (avatar != null) _avatar(avatar, avatarName)],
      );
      return (body['groupId'] ?? body['id']) as String;
    } on ApiException catch (e) {
      final unregistered = e.body['unregistered'];
      if (unregistered is List && unregistered.isNotEmpty) {
        throw UnregisteredMembersException(unregistered.cast());
      }
      rethrow;
    }
  }

  Future<GroupInfo> details(String groupId) async {
    final body = await _api.get('/groups/${pathSegment(groupId)}');
    return GroupInfo.fromJson(
      (body['group'] as Map? ?? body).cast<String, dynamic>(),
    );
  }

  /// Admins: renames the group and/or limits messaging to admins.
  Future<void> updateSettings(
    String groupId, {
    String? name,
    bool? adminOnlyMessaging,
  }) => _api.patch(
    '/groups/${pathSegment(groupId)}/settings',
    body: {'name': ?name?.trim(), 'adminOnlyMessaging': ?adminOnlyMessaging},
  );

  /// Admins: the group photo (not end-to-end encrypted). Returns its URL.
  Future<String?> uploadAvatar(
    String groupId,
    Uint8List bytes, {
    String? fileName,
  }) async {
    final body = await _api.postMultipart(
      '/groups/${pathSegment(groupId)}/avatar',
      files: [_avatar(bytes, fileName)],
    );
    return body['avatarUrl'] as String?;
  }

  /// Admins: adds people. Returns those who were added (members already in
  /// the group are skipped).
  Future<List<String>> addMembers(String groupId, List<String> members) async {
    final body = await _api.post(
      '/groups/${pathSegment(groupId)}/members',
      body: {'members': members},
    );
    return [for (final id in body['added'] as List? ?? const []) id as String];
  }

  /// Admins: removes someone else. To remove yourself, [leave].
  Future<void> removeMember(String groupId, String userId) => _api.delete(
    '/groups/${pathSegment(groupId)}/members/${pathSegment(userId)}',
  );

  Future<void> makeAdmin(String groupId, String userId) => _api.post(
    '/groups/${pathSegment(groupId)}/admins',
    body: {'userId': userId},
  );

  /// A group must keep at least one admin.
  Future<void> dismissAdmin(String groupId, String userId) => _api.delete(
    '/groups/${pathSegment(groupId)}/admins/${pathSegment(userId)}',
  );

  /// The last admin must make someone else admin first.
  Future<void> leave(String groupId) =>
      _api.post('/groups/${pathSegment(groupId)}/leave');

  /// Creator only: deletes the group and its history for everyone.
  Future<void> delete(String groupId) =>
      _api.delete('/groups/${pathSegment(groupId)}');

  static http.MultipartFile _avatar(Uint8List bytes, String? fileName) {
    final name = fileName ?? 'group.jpg';
    final type = switch (name.split('.').last.toLowerCase()) {
      'png' => 'png',
      'gif' => 'gif',
      'webp' => 'webp',
      _ => 'jpeg',
    };
    return http.MultipartFile.fromBytes(
      'avatar',
      bytes,
      filename: name,
      contentType: MediaType('image', type),
    );
  }
}

final groupsRepositoryProvider = Provider<GroupsRepository>(
  (ref) => GroupsRepository(ref.watch(apiClientProvider)),
);
