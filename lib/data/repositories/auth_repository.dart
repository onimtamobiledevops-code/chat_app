import 'dart:convert';

import 'package:cryptography/cryptography.dart';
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

  /// The server's reason, e.g. `pin_already_set`, when the screen should
  /// react to it.
  final String? code;

  /// Too many codes requested: when the server sends another.
  final DateTime? retryAt;

  const AuthException(this.message, {this.code, this.retryAt});

  @override
  String toString() => message;
}

/// How the server wants phone numbers verified. Admins switch to [sms]
/// (codes from ChatWBee's own SMS gateway) when Firebase is down.
enum OtpMethod { firebase, sms }

/// A code texted to [phoneNumber]. Check what the user types with
/// [AuthRepository.credentialFromCode].
class SentCode {
  final String phoneNumber;
  final OtpMethod method;

  /// Firebase's handles. `null` for [OtpMethod.sms].
  final String? verificationId;
  final int? resendToken;

  /// How long to wait before asking for another code.
  final Duration resendAfter;

  const SentCode({
    required this.phoneNumber,
    required this.method,
    this.verificationId,
    this.resendToken,
    this.resendAfter = const Duration(seconds: 30),
  });
}

/// Proof that the user owns a phone number: the SMS code they typed, or
/// Android reading the SMS by itself. Pass it to [AuthRepository.signIn].
class PhoneCredential {
  /// Firebase's `PhoneAuthCredential`, or a code from ChatWBee's own SMS.
  final Object raw;

  const PhoneCredential(this.raw);
}

/// A code texted by ChatWBee's own SMS gateway ([OtpMethod.sms]).
class _OwnSmsCode {
  final String phoneNumber;
  final String code;

  const _OwnSmsCode(this.phoneNumber, this.code);
}

/// The contract the UI depends on. Swap the implementation in
/// [authRepositoryProvider].
///
/// Signing up and logging in are the same step on the server: verify the
/// number with an SMS code, then exchange it for a session. The account's
/// [DeviceStatus] then says which screen comes next: linking, the App PIN
/// steps or the app.
abstract class AuthRepository {
  /// The saved session's account, or `null` when signed out. The device
  /// always starts locked, so the PIN is asked on every app start.
  Future<Account?> restoreSession();

  /// Re-reads the account and this device, e.g. to see whether it has been
  /// approved or linked.
  Future<Account> refreshAccount();

  /// Texts a code to [phoneNumber] (E.164), by Firebase or ChatWBee's own
  /// SMS, whichever the server asks for. Exactly one callback answers:
  /// [onCodeSent] once the SMS is on its way, then [onVerified] if Android
  /// reads it without the user typing it. [onFailed] reports errors.
  /// Pass the previous code as [resend] to send another.
  Future<void> sendCode(
    String phoneNumber, {
    SentCode? resend,
    required void Function(SentCode code) onCodeSent,
    required void Function(PhoneCredential credential) onVerified,
    required void Function(AuthException error) onFailed,
  });

  PhoneCredential credentialFromCode(SentCode sent, String smsCode);

  /// Signs in with a verified number: a log-in, or with [signUp] a new
  /// account's profile. A log-in for a number that never signed up throws
  /// an [AuthException] with the code `account_not_found`, and the server
  /// saves nothing.
  Future<Account> signIn(PhoneCredential credential, {SignUpDetails? signUp});

  /// Logs out on the server too, which deletes this device's PIN and link.
  Future<void> signOut();

  /// Forgets the session on this device without telling the server,
  /// e.g. after the server has already revoked it.
  Future<void> clearLocalSession();

  /// Errors from any request that change the screen: the session was
  /// revoked, the account restricted, a PIN is needed, too many wrong PINs,
  /// or the device must be linked. See [ApiException.changesAuthState].
  Stream<ApiException> get authErrors;

  /// Checks the one-time PIN an admin texted. Returns the next step,
  /// [PinStatus.createPin]. A wrong one-time PIN throws.
  Future<PinStatus> enterOneTimePin(String pin);

  /// Sets this device's own PIN, which unlocks it.
  Future<Account> createPin(String pin);

  /// Unlocks the app. A wrong PIN does NOT throw: the server answers the
  /// same way and the app is empty until the next unlock.
  Future<Account> unlock(String pin);

  /// Locks the app when it goes to the background.
  Future<void> lock();

  /// Asks the primary to link this pending device: returns the QR code.
  Future<DeviceLink> requestLink();

  /// Polls a [requestLink] request.
  Future<DeviceLink> checkLink(String linkId);

  /// Makes this device the primary without the recovery code. Every other
  /// device is signed out and old messages can't be read on any device.
  Future<Account> startOver();
}

/// Whether the app can't start after [error] on the way: the server
/// didn't answer, or is in trouble, and there's no [saved] account to start
/// with (MOBILE_INTEGRATION §15 "Lost connection").
bool cantStart(ApiException error, {required Account? saved}) =>
    saved == null && (error.isNetworkError || (error.statusCode ?? 0) >= 500);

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

  /// The last account read from the server, merged into partial answers.
  Account? _account;

  @override
  Stream<ApiException> get authErrors => _api.authErrors;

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
    _account = session.account;
    final Account account;
    try {
      account = await refreshAccount();
    } on ApiException catch (e) {
      if (e.isUnauthorized) {
        await clearLocalSession();
        return null;
      }
      // Offline or the server is down: carry on with the saved account. Its
      // device starts locked; the PIN is checked once the server answers.
      if (cantStart(e, saved: session.account)) rethrow;
      return session.account;
    }
    // Ask for the PIN on every app start, even if the server still has this
    // device unlocked (e.g. the app was closed without locking).
    if (account.device.pinStatus == PinStatus.unlocked) {
      return _account = account.copyWith(
        device: account.device.copyWith(pinStatus: PinStatus.locked),
      );
    }
    return account;
  }

  @override
  Future<Account> refreshAccount() async {
    final body = await _api.get('/users/me');
    final account = Account.fromJson(
      body['user'] as Map<String, dynamic>,
      device: DeviceStatus.fromJson(
        body['device'] as Map<String, dynamic>?,
        previous: _account?.device ?? const DeviceStatus(),
      ),
      fallbackCommunity: _account?.community,
    );
    await _save(account);
    return _uploadPendingAvatar(account);
  }

  @override
  Future<void> sendCode(
    String phoneNumber, {
    SentCode? resend,
    required void Function(SentCode code) onCodeSent,
    required void Function(PhoneCredential credential) onVerified,
    required void Function(AuthException error) onFailed,
  }) async {
    final OtpMethod method;
    try {
      method = await _otpMethod();
    } on ApiException catch (e) {
      onFailed(AuthException(e.message));
      return;
    }

    if (method == OtpMethod.sms) {
      try {
        final body = await _api.post(
          '/auth/request-code',
          authenticated: false,
          body: {'phoneNumber': phoneNumber},
        );
        onCodeSent(
          SentCode(
            phoneNumber: phoneNumber,
            method: OtpMethod.sms,
            resendAfter: Duration(
              seconds: (body['resendAfterSeconds'] as num?)?.toInt() ?? 60,
            ),
          ),
        );
        return;
      } on ApiException catch (e) {
        // 409: an admin has just switched back to Firebase.
        if (e.statusCode != 409) {
          onFailed(_ownSmsError(e));
          return;
        }
      }
    }

    try {
      await _firebaseAuth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        forceResendingToken: resend?.method == OtpMethod.firebase
            ? resend!.resendToken
            : null,
        timeout: const Duration(seconds: 60),
        codeSent: (verificationId, resendToken) => onCodeSent(
          SentCode(
            phoneNumber: phoneNumber,
            method: OtpMethod.firebase,
            verificationId: verificationId,
            resendToken: resendToken,
          ),
        ),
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
  PhoneCredential credentialFromCode(SentCode sent, String smsCode) =>
      PhoneCredential(switch (sent.method) {
        OtpMethod.sms => _OwnSmsCode(sent.phoneNumber, smsCode),
        OtpMethod.firebase => fb.PhoneAuthProvider.credential(
          verificationId: sent.verificationId!,
          smsCode: smsCode,
        ),
      });

  @override
  Future<Account> signIn(
    PhoneCredential credential, {
    SignUpDetails? signUp,
  }) async {
    final raw = credential.raw;
    final firebaseIdToken = raw is _OwnSmsCode
        ? await _verifyOwnSmsCode(raw)
        : await _firebaseIdToken(raw as fb.AuthCredential);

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
          // A log-in never registers an unknown number as a sign-up.
          'intent': signUp == null ? 'login' : 'signup',
          if (signUp != null && signUp.name.trim().isNotEmpty)
            'name': signUp.name.trim(),
        },
      );
    } on ApiException catch (e) {
      await _signOutOfFirebase();
      throw AuthException(switch (e.statusCode) {
        401 => 'Your number could not be verified. Please request a new code.',
        404 when e.code == 'account_not_found' =>
          'No account found for this number. Please sign up.',
        409 =>
          'Too many devices are signed in to this number. '
              'Sign out on another device and try again.',
        _ => e.message,
      }, code: e.code);
    }

    final device = DeviceStatus.fromJson(
      body['device'] as Map<String, dynamic>?,
    );
    final account = Account.fromJson(
      body['user'] as Map<String, dynamic>,
      fallbackStatus: body['accountStatus'],
      device: device,
    );
    final token = body['token'] as String;
    _api.token = token;
    _account = account;
    await _storage.saveSession(
      StoredSession(
        token: token,
        expiresAt: DateTime.tryParse(body['expiresAt'] as String? ?? ''),
        signalDeviceId: device.signalDeviceId,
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
    _api.forgetExpected();
    _account = null;
    await _storage.clearSession();
    await _signOutOfFirebase();
  }

  @override
  Future<PinStatus> enterOneTimePin(String pin) async {
    try {
      final body = await _api.post(
        '/auth/pin/one-time',
        body: {'pin': pin, 'deviceId': await _storage.deviceId()},
      );

      return PinStatus.parse(body['pinStatus']) ?? PinStatus.createPin;
    } on ApiException catch (e) {
      throw AuthException(switch (e.code) {
        'one_time_pin_incorrect' => _withTriesLeft(
          'That PIN is incorrect.',
          e.attemptsLeft,
        ),
        'one_time_pin_expired' =>
          'This PIN has expired or has already been used. '
              'Ask an admin to send you a new one.',
        'pin_already_set' => 'This phone already has a PIN.',
        _ => e.message,
      }, code: e.code);
    }
  }

  @override
  Future<Account> createPin(String pin) async {
    try {
      final body = await _api.post(
        '/auth/pin',
        body: {'pin': pin, 'deviceId': await _storage.deviceId()},
      );
      // The first unlock with a new PIN is never "empty", so the sign-up
      // selfie can go up now.
      return _uploadPendingAvatar(await _unlocked(body));
    } on ApiException catch (e) {
      throw AuthException(switch (e.code) {
        'pin_invalid' => 'Your PIN must be exactly 4 digits.',
        'pin_too_simple' =>
          "That PIN is too easy to guess. Don't use one digit four times "
              'or a run like 1234.',
        'one_time_pin_required' =>
          'More than 15 minutes have passed. '
              'Ask an admin to send you a new one-time PIN.',
        'pin_already_set' => 'This phone already has a PIN.',
        _ => e.message,
      }, code: e.code);
    }
  }

  @override
  Future<Account> unlock(String pin) async {
    _api.forgetExpected();
    final body = await _api.post(
      '/auth/unlock',
      body: {
        'pin': pin,
        'deviceId': await _storage.deviceId(),
        'platform': _platform,
      },
    );
    return _unlocked(body);
  }

  @override
  Future<void> lock() async {
    _api.forgetExpected();
    try {
      await _api.post('/auth/lock');
    } on ApiException catch (e) {
      // The server also locks a device that has been idle for a while.
      debugPrint('Lock request failed: $e');
    }
  }

  @override
  Future<DeviceLink> requestLink() async {
    // A fresh X25519 key pair per request. The primary seals the history
    // keyring to the public key in the QR code.
    final keyPair = await X25519().newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    await _storage.saveLinkPrivateKey(await keyPair.extractPrivateKeyBytes());
    final body = await _api.post(
      '/devices/link',
      body: {'publicKey': base64Encode(publicKey.bytes)},
    );
    return DeviceLink.fromJson(body);
  }

  @override
  Future<DeviceLink> checkLink(String linkId) async =>
      DeviceLink.fromJson(await _api.get('/devices/link/$linkId'));

  @override
  Future<Account> startOver() async {
    await _api.post('/history/reset', body: {'confirm': true});
    return refreshAccount();
  }

  Future<OtpMethod> _otpMethod() async {
    try {
      final body = await _api.get('/auth/otp-method', authenticated: false);
      return body['method'] == 'sms' ? OtpMethod.sms : OtpMethod.firebase;
    } on ApiException catch (e) {
      if (e.isNetworkError) rethrow;
      // A server without the setting only knows Firebase.
      return OtpMethod.firebase;
    }
  }

  /// Exchanges a code from ChatWBee's own SMS for the proof that
  /// `/auth/verify` accepts in place of a Firebase token.
  Future<String> _verifyOwnSmsCode(_OwnSmsCode sms) async {
    try {
      final body = await _api.post(
        '/auth/verify-code',
        authenticated: false,
        body: {'phoneNumber': sms.phoneNumber, 'code': sms.code},
      );
      return body['firebaseIdToken'] as String;
    } on ApiException catch (e) {
      throw AuthException(switch (e.statusCode) {
        401 => _withTriesLeft(
          'That code is incorrect or has expired.',
          e.attemptsLeft,
        ),
        409 =>
          'The way we verify numbers has just changed. '
              'Please request a new code.',
        _ => _ownSmsError(e).message,
      });
    }
  }

  Future<String> _firebaseIdToken(fb.AuthCredential credential) async {
    try {
      final result = await _firebaseAuth.signInWithCredential(credential);
      final idToken = await result.user?.getIdToken();
      if (idToken == null) {
        throw const AuthException(
          'Could not verify your number. Please try again.',
        );
      }
      return idToken;
    } on fb.FirebaseAuthException catch (e) {
      throw _firebaseError(e);
    }
  }

  /// Reads the answer to `/auth/pin` or `/auth/unlock`.
  Future<Account> _unlocked(Map<String, dynamic> body) async {
    // The chat list comes along, empty after a wrong PIN: no need to ask
    // for it, so it's there at once on a slow connection too.
    final chats = body['chats'];
    if (chats is List) _api.expect('/chats', {'chats': chats});
    final previous = _account;
    final device = DeviceStatus.fromJson(
      body['device'] as Map<String, dynamic>?,
      pinStatus: body['pinStatus'] ?? PinStatus.unlocked.apiName,
      previous: previous?.device ?? const DeviceStatus(),
    );
    final user = body['user'] as Map<String, dynamic>?;
    if (user == null && previous == null) return refreshAccount();
    final account = user != null
        ? Account.fromJson(
            user,
            fallbackStatus: previous?.status.name,
            device: device,
            fallbackCommunity: previous?.community,
          )
        : previous!.copyWith(device: device);
    await _save(account);
    return account;
  }

  Future<void> _save(Account account) async {
    _account = account;
    await _storage.saveAccount(account);
  }

  static String _withTriesLeft(String message, int? attemptsLeft) {
    if (attemptsLeft == null) return message;
    if (attemptsLeft <= 0) return '$message No tries left.';
    final tries = attemptsLeft == 1 ? 'try' : 'tries';
    return '$message $attemptsLeft $tries left.';
  }

  static AuthException _ownSmsError(ApiException e) {
    debugPrint('SMS code error: ${e.statusCode} ${e.code} $e');
    final tooMany = e.statusCode == 429;
    return AuthException(switch (e.statusCode) {
      400 => 'That mobile number is not valid.',
      // The server says which limit: a minute between codes, or so many an
      // hour for the number or the network (MOBILE_INTEGRATION §3).
      429 =>
        e.body['error'] as String? ??
            'Too many codes requested. Please try again later.',
      502 ||
      503 => "We couldn't send the SMS right now. Please try again later.",
      _ => e.message,
    }, retryAt: tooMany ? e.blockedUntil : null);
  }

  /// Uploads the sign-up selfie once the account may change its profile:
  /// approved, linked and unlocked. A failed upload is kept and retried on
  /// the next refresh.
  Future<Account> _uploadPendingAvatar(Account account) async {
    if (!account.canUseApp) return account;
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
          photoUrl: pictureUrl(body['profileImageUrl']),
        ),
      );
      await _save(updated);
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
