import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/crypto/vault.dart';

/// The favourite chats that earlier versions of the app kept on this phone,
/// as chat ids for each user who signed in here. The server keeps them now
/// (MOBILE_INTEGRATION §7 "Favourites"), so they're sent to it once and
/// then forgotten here: see `ChatsNotifier`. Another user's stay until
/// they sign in.
class FavouritesStore {
  FavouritesStore([JsonVault? vault])
    : _vault = vault ?? EncryptedFileVault('favourites');

  final JsonVault _vault;
  final _queue = SerialQueue();

  Future<Set<String>> read(String userId) => _queue.run(() async {
    final ids = (await _vault.read())[userId];
    return {if (ids is List) ...ids.whereType<String>()};
  });

  /// Keeps [chatIds] for [userId]. With nobody's left, the file goes.
  Future<void> write(String userId, Set<String> chatIds) =>
      _queue.run(() async {
        final all = await _vault.read();
        if (chatIds.isEmpty) {
          all.remove(userId);
        } else {
          all[userId] = chatIds.toList();
        }
        await (all.isEmpty ? _vault.delete() : _vault.write(all));
      });

  /// Forgets [userId]'s, or everyone's.
  Future<void> forget({String? userId}) =>
      userId == null ? _queue.run(_vault.delete) : write(userId, const {});
}

final favouritesStoreProvider = Provider<FavouritesStore>(
  (ref) => FavouritesStore(),
);
