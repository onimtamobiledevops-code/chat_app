import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/data/sources/favourites_store.dart';
import 'package:flutter_test/flutter_test.dart';

const _kasun = '+94771234567', _nimali = '+94770000002';

void main() {
  test(
    "each user's favourites are kept apart, and through a restart",
    () async {
      final vault = MemoryVault();
      final store = FavouritesStore(vault);
      expect(await store.read(_kasun), isEmpty);
      await store.write(_kasun, {'a', 'b'});
      await store.write(_nimali, {'b'});

      final restarted = FavouritesStore(vault);
      expect(await restarted.read(_kasun), {'a', 'b'});
      expect(await restarted.read(_nimali), {'b'});

      await restarted.write(_kasun, const {});
      expect(await restarted.read(_kasun), isEmpty);
      expect(vault.data.keys, [_nimali]);
    },
  );

  test('saves made at the same time all stay', () async {
    final store = FavouritesStore(MemoryVault());
    await Future.wait([
      store.write(_kasun, {'a'}),
      store.write(_nimali, {'b'}),
      store.write(_kasun, {'a', 'c'}),
    ]);
    expect(await store.read(_kasun), {'a', 'c'});
    expect(await store.read(_nimali), {'b'});
  });

  test('forgets one user, or everyone', () async {
    final vault = MemoryVault();
    final store = FavouritesStore(vault);
    await store.write(_kasun, {'a'});
    await store.write(_nimali, {'b'});
    await store.forget(userId: _kasun);
    expect(await store.read(_kasun), isEmpty);
    expect(await store.read(_nimali), {'b'});

    await store.forget();
    expect(await store.read(_nimali), isEmpty);
    expect(vault.data, isEmpty);
  });

  test('anything else in the file is passed over', () async {
    final vault = MemoryVault()
      ..data = {
        _kasun: ['a', 3, null],
        _nimali: 'b',
      };
    final store = FavouritesStore(vault);
    expect(await store.read(_kasun), {'a'});
    expect(await store.read(_nimali), isEmpty);
  });
}
