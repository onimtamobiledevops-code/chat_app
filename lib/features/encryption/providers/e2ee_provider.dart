import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/e2ee_repository.dart';
import '../../../data/repositories/profile_repository.dart';
import '../../auth/providers/auth_provider.dart';

/// Whether this device's encryption keys and message history are in order
/// (MOBILE_INTEGRATION §5): `null` until checked after unlocking.
///
/// [check] runs after every unlock and when a push says history changed.
/// Once [E2eeReady], later checks run in the background, so the chats
/// stay open while they do.
class E2eeNotifier extends AsyncNotifier<E2eeState?> {
  E2eeRepository get _repository => ref.read(e2eeRepositoryProvider);

  bool _checking = false;

  @override
  Future<E2eeState?> build() async {
    // Start again for another account, or when this device's role
    // changes (linked, restored, promoted to primary).
    ref.watch(
      authProvider.select(
        (auth) => (auth.value?.user.id, auth.value?.device.role),
      ),
    );
    return null;
  }

  Account? get _account {
    final account = ref.read(authProvider).value;
    return account != null && account.canUseApp ? account : null;
  }

  /// Uploads keys if needed and asks the server what history needs.
  Future<void> check() async {
    final account = _account;
    if (account == null || _checking) return;
    _checking = true;
    final wasReady = state.value is E2eeReady;
    if (!wasReady) state = const AsyncLoading();
    try {
      final next = await _repository.bootstrap(account);
      if (_account?.user.id != account.user.id) return;
      state = AsyncData(next);
      if (next is E2eeReady) _setOnline();
    } on Object catch (e, stack) {
      debugPrint('Encryption check failed: $e');
      if (_account?.user.id != account.user.id || wasReady) return;
      if (e is ApiException && e.changesAuthState) {
        // AuthGate is moving to another screen; check again after.
        state = const AsyncData(null);
      } else if (e is ApiException &&
          e.isNetworkError &&
          await _repository.isSetUp(account.user.id)) {
        // Offline: open with the keys this phone already has.
        state = const AsyncData(E2eeReady());
      } else {
        state = AsyncError(e, stack);
      }
    } finally {
      _checking = false;
    }
  }

  void _setOnline() {
    ref
        .read(profileRepositoryProvider)
        .setOnline(true)
        .catchError((Object e) => debugPrint('Presence update failed: $e'));
  }

  /// First setup on a primary: [code] is the recovery code the user just
  /// wrote down.
  Future<void> setUpHistory(String code) async {
    final account = _account;
    if (account == null) return;
    await _repository.setUpHistory(account, code);
    await _recheck();
  }

  /// A primary that lost its keyring opens the backup with its code.
  Future<void> restore(String code) async {
    final account = _account;
    if (account == null) return;
    await _repository.restore(account, code, becomePrimary: false);
    await _recheck();
  }

  /// A primary without its recovery code starts history over.
  Future<void> startOver() async {
    final account = _account;
    if (account == null) return;
    await _repository.resetHistory(account);
    await _recheck();
  }

  Future<void> _recheck() async {
    state = const AsyncLoading();
    await check();
  }
}

final e2eeProvider = AsyncNotifierProvider<E2eeNotifier, E2eeState?>(
  E2eeNotifier.new,
);
