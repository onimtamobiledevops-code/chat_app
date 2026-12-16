import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/crypto/vault.dart';

/// The favourite chats of each user who signed in on this phone, as chat
/// ids (MOBILE_INTEGRATION §7 "Favourites"). Only kept here: the server
/// doesn't know them, so each of a user's devices has its own.
///
/// They stay through a logout, so signing in again brings them back.
class FavouritesStore {
  FavouritesStore([JsonVault? vault])
    : _vault = vault ?? EncryptedFileVault('favourites');

  final JsonVault _vault;
  final _queue = SerialQueue();

  Future<Set<String>> read(String userId) => _queue.run(() async {
    final ids = (await _vault.read())[userId];
    return {if (ids is List) ...ids.whereType<String>()};
  });

  Future<void> write(String userId, Set<String> chatIds) =>
      _queue.run(() async {
        final all = await _vault.read();
        if (chatIds.isEmpty) {
          all.remove(userId);
        } else {
          all[userId] = chatIds.toList();
        }
        await _vault.write(all);
      });

  /// Forgets [userId]'s, or everyone's.
  Future<void> forget({String? userId}) =>
      userId == null ? _queue.run(_vault.delete) : write(userId, const {});
}

final favouritesStoreProvider = Provider<FavouritesStore>(
  (ref) => FavouritesStore(),
);
