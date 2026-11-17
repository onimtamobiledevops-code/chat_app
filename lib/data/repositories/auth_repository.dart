import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/models.dart';

class AuthException implements Exception {
  final String message;

  const AuthException(this.message);

  @override
  String toString() => message;
}

/// The contract the UI depends on. Add a `FirebaseAuthRepository` (etc.)
/// that implements this and swap it in [authRepositoryProvider].
abstract class AuthRepository {
  Future<User?> currentUser();

  /// Signs in the account that owns [pin].
  /// Throws [AuthException] when no account uses it.
  Future<User> signInWithPin(String pin);
  Future<User> signUp(SignUpRequest request);
  Future<void> signOut();
}

class DummyAuthRepository implements AuthRepository {
  static const demoPin = '1234';

  static const _demoUser = User(id: 'me', name: 'Demo User', isOnline: true);

  User? _user;

  /// Signed-up accounts, keyed by their PIN.
  final Map<String, User> _accountsByPin = {};

  @override
  Future<User?> currentUser() async => _user;

  @override
  Future<User> signInWithPin(String pin) async {
    await Future.delayed(const Duration(milliseconds: 800));
    final account = pin == demoPin ? _demoUser : _accountsByPin[pin];
    if (account == null) {
      throw const AuthException('Incorrect PIN. Please try again.');
    }
    return _user = account;
  }

  @override
  Future<User> signUp(SignUpRequest request) async {
    await Future.delayed(const Duration(milliseconds: 500));
    final accounts = [_demoUser, ..._accountsByPin.values];

    final mobileNumber = request.mobileNumber.trim();
    if (accounts.any((account) => account.mobileNumber == mobileNumber)) {
      throw const AuthException(
        'An account with this mobile number already exists.',
      );
    }

    final membershipNumber = request.membershipNumber.trim();
    if (accounts.any(
      (account) => account.membershipNumber == membershipNumber,
    )) {
      throw const AuthException(
        'An account with this membership number already exists.',
      );
    }

    final pin = request.pin;
    if (pin == demoPin || _accountsByPin.containsKey(pin)) {
      throw const AuthException(
        'This PIN is not available. Please choose a different PIN.',
      );
    }

    final user = User(
      id: 'member-${DateTime.now().microsecondsSinceEpoch}',
      name: request.name.trim(),
      isOnline: true,
      membershipNumber: membershipNumber,
      mobileNumber: mobileNumber,
      remarks: request.remarks?.trim(),
      photoBytes: request.photoBytes,
    );
    _accountsByPin[pin] = user;
    return _user = user;
  }

  @override
  Future<void> signOut() async => _user = null;
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => DummyAuthRepository(),
);
