import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../../data/repositories/auth_repository.dart';

/// The signed-in account, or `null` when signed out.
///
/// Methods throw [AuthException] (or `ApiException`) for the caller to show,
/// so a failed attempt never kicks the app out of its current state.
class AuthNotifier extends AsyncNotifier<Account?> {
  AuthRepository get _repository => ref.read(authRepositoryProvider);

  @override
  Future<Account?> build() async {
    final repository = ref.watch(authRepositoryProvider);
    // Any request can find the session revoked (back to sign-in) or the
    // account suspended (back to the approval screen).
    final subscription = repository.authErrors.listen((error) async {
      try {
        if (error.isUnauthorized) {
          await repository.clearLocalSession();
          state = const AsyncData(null);
        } else if (error.isAccountRestricted) {
          await refresh();
        }
      } on Object catch (e) {
        debugPrint('Could not handle $error: $e');
      }
    });
    ref.onDispose(subscription.cancel);
    return repository.restoreSession();
  }

  Future<void> sendCode(
    String phoneNumber, {
    int? resendToken,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(PhoneCredential credential) onVerified,
    required void Function(AuthException error) onFailed,
  }) => _repository.sendCode(
    phoneNumber,
    resendToken: resendToken,
    onCodeSent: onCodeSent,
    onVerified: onVerified,
    onFailed: onFailed,
  );

  PhoneCredential credentialFromCode(String verificationId, String smsCode) =>
      _repository.credentialFromCode(verificationId, smsCode);

  Future<void> signIn(
    PhoneCredential credential, {
    SignUpDetails? signUp,
  }) async {
    final account = await _repository.signIn(credential, signUp: signUp);
    state = AsyncData(account);
  }

  /// Re-reads the account, e.g. to see whether it has been approved.
  Future<void> refresh() async {
    if (state.value == null) return;
    state = AsyncData(await _repository.refreshAccount());
  }

  Future<void> signOut() async {
    await _repository.signOut();
    state = const AsyncData(null);
  }
}

final authProvider = AsyncNotifierProvider<AuthNotifier, Account?>(
  AuthNotifier.new,
);
