import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../../core/network/api_client.dart';
import '../models/models.dart';
import '../sources/session_storage.dart';

class AuthException implements Exception {
  final String message;

  const AuthException(this.message);

  @override
  String toString() => message;
}

/// Proof that the user owns a phone number: the SMS code they typed, or
/// Android reading the SMS by itself. Pass it to [AuthRepository.signIn].
class PhoneCredential {
  /// The provider's own credential, e.g. Firebase's `PhoneAuthCredential`.
  final Object raw;

  const PhoneCredential(this.raw);
}

/// The result of [AuthRepository.checkPin].
class PinCheck {
  final bool isCorrect;

  /// Wrong PINs still allowed before the user must verify by SMS again.
  final int attemptsLeft;

  const PinCheck.correct() : isCorrect = true, attemptsLeft = 0;

  const PinCheck.wrong(this.attemptsLeft) : isCorrect = false;
}

/// The contract the UI depends on. Swap the implementation in
/// [authRepositoryProvider].
///
/// Signing up and logging in are the same step on the server: verify the
/// number with an SMS code, then exchange it for a session.
abstract class AuthRepository {
  /// The saved session's account, or `null` when signed out.
  Future<Account?> restoreSession();

  /// Re-reads the account, e.g. to see whether it has been approved.
  Future<Account> refreshAccount();

  /// Texts a code to [phoneNumber] (E.164). Exactly one callback answers:
  /// [onCodeSent] once the SMS is on its way, then [onVerified] if Android
  /// reads it without the user typing it. [onFailed] reports errors.
  Future<void> sendCode(
    String phoneNumber, {
    int? resendToken,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(PhoneCredential credential) onVerified,
    required void Function(AuthException error) onFailed,
  });

  PhoneCredential credentialFromCode(String verificationId, String smsCode);

  /// Signs in with a verified number. [signUp] fills in a new profile.
  Future<Account> signIn(PhoneCredential credential, {SignUpDetails? signUp});

  Future<void> signOut();

  /// Forgets the session on this device without telling the server,
  /// e.g. after the server has already revoked it.
  Future<void> clearLocalSession();

  /// The session was revoked (401) or the account was restricted (403).
  Stream<ApiException> get authErrors;

  /// The 4-digit PIN that logs in on this phone while the session lasts.
  /// The server has no PIN, so it lives only on the device and is
  /// removed with the session.
  Future<bool> hasPin();

  Future<void> setPin(String pin);

  Future<PinCheck> checkPin(String pin);
}

class ChatWBeeAuthRepository implements AuthRepository {
  ChatWBeeAuthRepository({
    required ApiClient api,
    required SessionStorage storage,
    fb.FirebaseAuth? firebaseAuth,
  }) : _api = api,
       _storage = storage,
       _firebaseAuth = firebaseAuth ?? fb.FirebaseAuth.instance;

  final ApiClient _api;
  final SessionStorage _storage;
  final fb.FirebaseAuth _firebaseAuth;

  /// Wrong PINs in a row before the app asks for an SMS code again.
  static const maxPinAttempts = 5;

  @override
  Stream<ApiException> get authErrors => _api.authErrors;

  @override
  Future<bool> hasPin() => _storage.hasPin();

  @override
  Future<void> setPin(String pin) => _storage.savePin(pin);

  @override
  Future<PinCheck> checkPin(String pin) async {
    if (await _storage.pinMatches(pin)) {
      await _storage.resetPinFailures();
      return const PinCheck.correct();
    }
    final failures = await _storage.recordPinFailure();
    return PinCheck.wrong(max(0, maxPinAttempts - failures));
  }

  @override
  Future<Account?> restoreSession() async {
    await _storage.forgetPreviousInstall();
    final session = await _storage.readSession();
    if (session == null) return null;
    if (session.isExpired) {
      await clearLocalSession();
      return null;
    }

    _api.token = session.token;
    try {
      return await refreshAccount();
    } on ApiException catch (e) {
      if (e.isUnauthorized) {
        await clearLocalSession();
        return null;
      }
      // Offline or the server is down: carry on with the saved account.
      return session.account;
    }
  }

  @override
  Future<Account> refreshAccount() async {
    final body = await _api.get('/users/me');
    final account = Account.fromJson(body['user'] as Map<String, dynamic>);
    await _storage.saveAccount(account);
    return _uploadPendingAvatar(account);
  }

  @override
  Future<void> sendCode(
    String phoneNumber, {
    int? resendToken,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(PhoneCredential credential) onVerified,
    required void Function(AuthException error) onFailed,
  }) async {
    try {
      await _firebaseAuth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        forceResendingToken: resendToken,
        timeout: const Duration(seconds: 60),
        codeSent: onCodeSent,
        verificationCompleted: (credential) =>
            onVerified(PhoneCredential(credential)),
        verificationFailed: (e) => onFailed(_firebaseError(e)),
        codeAutoRetrievalTimeout: (_) {},
      );
    } on fb.FirebaseAuthException catch (e) {
      onFailed(_firebaseError(e));
    }
  }

  @override
  PhoneCredential credentialFromCode(String verificationId, String smsCode) =>
      PhoneCredential(
        fb.PhoneAuthProvider.credential(
          verificationId: verificationId,
          smsCode: smsCode,
        ),
      );

  @override
  Future<Account> signIn(
    PhoneCredential credential, {
    SignUpDetails? signUp,
  }) async {
    final String firebaseIdToken;
    try {
      final result = await _firebaseAuth.signInWithCredential(
        credential.raw as fb.AuthCredential,
      );
      final idToken = await result.user?.getIdToken();
      if (idToken == null) {
        throw const AuthException(
          'Could not verify your number. Please try again.',
        );
      }
      firebaseIdToken = idToken;
    } on fb.FirebaseAuthException catch (e) {
      throw _firebaseError(e);
    }

    final deviceName = await _deviceName();
    final Map<String, dynamic> body;
    try {
      body = await _api.post(
        '/auth/verify',
        authenticated: false,
        body: {
          'firebaseIdToken': firebaseIdToken,
          'deviceId': await _storage.deviceId(),
          'platform': _platform,
          'deviceName': ?deviceName,
          if (signUp != null && signUp.name.trim().isNotEmpty)
            'name': signUp.name.trim(),
        },
      );
    } on ApiException catch (e) {
      await _signOutOfFirebase();
      throw AuthException(switch (e.statusCode) {
        401 => 'Your number could not be verified. Please request a new code.',
        409 =>
          'Too many devices are signed in to this number. '
              'Sign out on another device and try again.',
        _ => e.message,
      });
    }

    final device = body['device'] as Map<String, dynamic>?;
    final account = Account.fromJson(
      body['user'] as Map<String, dynamic>,
      fallbackStatus: body['accountStatus'],
    );
    final token = body['token'] as String;
    _api.token = token;
    await _storage.saveSession(
      StoredSession(
        token: token,
        expiresAt: DateTime.tryParse(body['expiresAt'] as String? ?? ''),
        signalDeviceId: device?['signalDeviceId'] as int?,
        account: account,
      ),
    );

    final photo = signUp?.photoBytes;
    if (photo != null) await _storage.savePendingAvatar(photo);
    return _uploadPendingAvatar(account);
  }

  @override
  Future<void> signOut() async {
    try {
      await _api.post('/auth/logout');
    } on ApiException catch (e) {
      // Still sign out here; the server drops the session when it expires.
      debugPrint('Logout request failed: $e');
    }
    await clearLocalSession();
  }

  @override
  Future<void> clearLocalSession() async {
    _api.token = null;
    await _storage.clearSession();
    await _signOutOfFirebase();
  }

  /// Uploads the sign-up selfie once the account may change its profile.
  /// A failed upload is kept and retried on the next refresh.
  Future<Account> _uploadPendingAvatar(Account account) async {
    if (!account.isApproved) return account;
    final photo = await _storage.readPendingAvatar();
    if (photo == null) return account;

    try {
      final body = await _api.postMultipart(
        '/users/me/avatar',
        files: [
          http.MultipartFile.fromBytes(
            'avatar',
            photo,
            filename: 'avatar.jpg',
            contentType: MediaType('image', 'jpeg'),
          ),
        ],
      );
      await _storage.clearPendingAvatar();
      final updated = account.copyWith(
        user: account.user.copyWith(
          photoUrl: body['profileImageUrl'] as String?,
        ),
      );
      await _storage.saveAccount(updated);
      return updated;
    } on ApiException catch (e) {
      debugPrint('Profile photo upload failed, will retry: $e');
      return account;
    }
  }

  Future<void> _signOutOfFirebase() async {
    try {
      await _firebaseAuth.signOut();
    } on Object catch (e) {
      debugPrint('Firebase sign-out failed: $e');
    }
  }

  static String get _platform {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => 'other',
    };
  }

  /// The phone's model, e.g. "Samsung SM-S918B" or "iPhone 16 Pro", shown
  /// in the account's device list. `null` if it can't be read.
  static Future<String?> _deviceName() async {
    if (kIsWeb) return null;
    try {
      final info = DeviceInfoPlugin();
      final String name;
      switch (defaultTargetPlatform) {
        case TargetPlatform.android:
          final android = await info.androidInfo;
          final maker = android.manufacturer.trim();
          final model = android.model.trim();
          name = model.toLowerCase().startsWith(maker.toLowerCase())
              ? model
              : '${_capitalize(maker)} $model';
        case TargetPlatform.iOS:
          final ios = await info.iosInfo;
          name = ios.modelName.trim().isNotEmpty ? ios.modelName : ios.model;
        default:
          return null;
      }
      final trimmed = name.trim();
      if (trimmed.isEmpty) return null;
      // The server accepts at most 100 characters.
      return trimmed.length > 100 ? trimmed.substring(0, 100) : trimmed;
    } on Object catch (e) {
      debugPrint('Could not read device name: $e');
      return null;
    }
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static AuthException _firebaseError(fb.FirebaseAuthException e) {
    debugPrint('Firebase phone auth error: ${e.code} ${e.message}');
    return AuthException(switch (e.code) {
      'invalid-verification-code' =>
        'That code is incorrect. Please try again.',
      'session-expired' ||
      'code-expired' => 'This code has expired. Please request a new one.',
      'invalid-phone-number' => 'That mobile number is not valid.',
      'too-many-requests' =>
        'Too many attempts from this device. Please try again later.',
      'quota-exceeded' => 'SMS limit reached. Please try again later.',
      'network-request-failed' =>
        "Can't connect. Check your internet connection.",
      _ => e.message ?? 'Could not verify your number. Please try again.',
    });
  }
}

final sessionStorageProvider = Provider<SessionStorage>(
  (ref) => SessionStorage(),
);

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => ChatWBeeAuthRepository(
    api: ref.watch(apiClientProvider),
    storage: ref.watch(sessionStorageProvider),
  ),
);
