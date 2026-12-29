import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/privacy_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../chats/providers/chats_provider.dart';

/// The user's privacy switches (MOBILE_INTEGRATION §7 "Privacy settings").
/// Asked for again each time the app is unlocked, as another device may
/// have changed them; kept while it's locked. What's live from Firestore
/// (presence, typing) depends on them.
class PrivacyNotifier extends AsyncNotifier<PrivacySettings> {
  PrivacyRepository get _repository => ref.read(privacyRepositoryProvider);

  /// Changes on their way to the server.
  var _changing = 0;

  @override
  Future<PrivacySettings> build() async {
    ref.listen(authProvider.select((auth) => auth.value?.canUseApp ?? false), (
      wasOpen,
      isOpen,
    ) {
      // Riverpod keeps the last ones while they load, and if that fails.
      if (isOpen && wasOpen != true) ref.invalidateSelf();
    });
    if (!(ref.read(authProvider).value?.canUseApp ?? false)) {
      return const PrivacySettings();
    }
    return _repository.load();
  }

  /// Hides [which] or shows it again: on screen at once, then on the
  /// server, and back as it was if that fails (which is rethrown).
  Future<void> change(PrivacySwitch which, {required bool hide}) async {
    final before = state.value ?? const PrivacySettings();
    if (before.hides(which) == hide) return;
    state = AsyncData(before.hiding(which, hide));
    _changing++;
    PrivacySettings? saved;
    try {
      saved = await _repository.change(which, hide);
    } on Object {
      if (ref.mounted) {
        final now = state.value ?? before;
        state = AsyncData(now.hiding(which, !hide));
      }
      rethrow;
    } finally {
      _changing--;
    }
    if (!ref.mounted) return;
    // Not while another change is on its way: this answer doesn't have it.
    if (saved != null && _changing == 0) state = AsyncData(saved);
    // The chat list's ticks and green dots are the server's, and change.
    if (which != PrivacySwitch.typing) {
      unawaited(ref.read(chatsProvider.notifier).refresh());
    }
  }
}

final privacyProvider = AsyncNotifierProvider<PrivacyNotifier, PrivacySettings>(
  PrivacyNotifier.new,
);

/// For `ref.watch(privacyProvider.select(hidden(which)))`: whether the user
/// hides [which], and so sees nobody's. Not while it isn't known yet.
bool Function(AsyncValue<PrivacySettings>) hidden(PrivacySwitch which) =>
    (privacy) => privacy.value?.hides(which) ?? false;
