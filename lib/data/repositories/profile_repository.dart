import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../../core/network/api_client.dart';
import '../../core/utils/photo.dart';
import '../models/models.dart';

/// Profiles, presence and contact discovery (MOBILE_INTEGRATION §6).
class ProfileRepository {
  ProfileRepository(this._api);

  final ApiClient _api;

  /// The server takes at most this many numbers per request.
  static const matchBatch = 2000;

  /// Changes the display name and/or about text. An empty [about] clears
  /// it.
  Future<User> update({String? name, String? about}) async {
    final body = await _api.put(
      '/users/me',
      body: {'name': ?name, 'about': ?about},
    );
    return User.fromJson(body['user'] as Map<String, dynamic>);
  }

  /// Uploads a profile photo (not end-to-end encrypted). Returns its URL.
  /// The type sent comes from the photo itself; [fileName] is left out,
  /// as a picker may hand over another format under a `.jpg` name.
  Future<String?> uploadAvatar(Uint8List bytes, {String? fileName}) async {
    final type = checkPhoto(bytes);
    final body = await _api.postMultipart(
      '/users/me/avatar',
      files: [
        http.MultipartFile.fromBytes(
          'avatar',
          bytes,
          filename: photoFileName('avatar', type),
          contentType: MediaType('image', type),
        ),
      ],
    );
    return body['profileImageUrl'] as String?;
  }

  /// Online while the app is open and unlocked.
  Future<void> setOnline(bool online) =>
      _api.put('/users/me/status', body: {'isOnline': online});

  Future<User> user(String userId) async {
    final body = await _api.get('/users/${pathSegment(userId)}');
    return User.fromJson(body['user'] as Map<String, dynamic>);
  }

  /// The address book's numbers that are on ChatWBee, with the numbers
  /// as sent, so each can be matched back to its contact.
  Future<List<(User, List<String>)>> matchContacts(
    List<String> phoneNumbers,
  ) async {
    final matches = <String, (User, List<String>)>{};
    for (var start = 0; start < phoneNumbers.length; start += matchBatch) {
      final batch = phoneNumbers.sublist(
        start,
        (start + matchBatch).clamp(0, phoneNumbers.length),
      );
      final body = await _api.post(
        '/users/contacts/match',
        body: {'phoneNumbers': batch},
      );
      for (final json in body['users'] as List? ?? const []) {
        final map = (json as Map).cast<String, dynamic>();
        final user = User.fromJson(map);
        final numbers = [
          ...?matches[user.id]?.$2,
          for (final number in map['matchedNumbers'] as List? ?? const [])
            number as String,
        ];
        matches[user.id] = (user, numbers);
      }
    }
    return matches.values.toList();
  }

  /// Who on ChatWBee has [phoneNumber], written any way; null if nobody.
  /// Unlike with [matchContacts] they don't become the user's contact, who
  /// would see the user's statuses.
  Future<User?> findByNumber(String phoneNumber) async {
    final body = await _api.post(
      '/users/contacts/match',
      body: {
        'phoneNumbers': [phoneNumber],
        'lookupOnly': true,
      },
    );
    final found = (body['users'] as List? ?? const []).firstOrNull as Map?;
    return found == null ? null : User.fromJson(found.cast<String, dynamic>());
  }
}

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => ProfileRepository(ref.watch(apiClientProvider)),
);
