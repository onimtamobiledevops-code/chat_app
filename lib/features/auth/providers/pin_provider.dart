import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/auth_repository.dart';
import 'auth_provider.dart';

const pinLength = 4;

enum PinStatus {
  /// Just verified by SMS: the user must choose a PIN.
  notSet,

  /// The app was opened with a saved session: the PIN logs in.
  locked,
  unlocked,
}

/// The PIN that logs in on this phone. Checked only when a different
/// account signs in, so refreshing the account never locks the app.
class PinNotifier extends AsyncNotifier<PinStatus> {
  AuthRepository get _repository => ref.read(authRepositoryProvider);

  @override
  Future<PinStatus> build() async {
    final userId = await ref.watch(
      authProvider.selectAsync((account) => account?.user.id),
    );
    if (userId == null) return PinStatus.notSet;
    return await _repository.hasPin() ? PinStatus.locked : PinStatus.notSet;
  }

  Future<void> create(String pin) async {
    await _repository.setPin(pin);
    state = const AsyncData(PinStatus.unlocked);
  }

  /// Throws [AuthException] for a wrong PIN. After too many, signs out so
  /// the number has to be verified by SMS again.
  Future<void> logIn(String pin) async {
    final check = await _repository.checkPin(pin);
    if (check.isCorrect) {
      state = const AsyncData(PinStatus.unlocked);
      return;
    }
    if (check.attemptsLeft == 0) {
      await ref.read(authProvider.notifier).signOut();
      throw const AuthException(
        'Too many wrong PINs. Log in with your mobile number again.',
      );
    }
    final tries = check.attemptsLeft == 1 ? 'try' : 'tries';
    throw AuthException('Incorrect PIN. ${check.attemptsLeft} $tries left.');
  }
}

final pinProvider = AsyncNotifierProvider<PinNotifier, PinStatus>(
  PinNotifier.new,
);
