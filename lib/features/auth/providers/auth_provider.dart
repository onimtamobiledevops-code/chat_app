import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/auth_repository.dart';
import '../../../data/repositories/attachment_repository.dart';
import '../../../data/repositories/e2ee_repository.dart';
import '../../../data/sources/favourites_store.dart';
import '../../presence/presence_heartbeat.dart';
import '../../realtime/typing_sender.dart';

/// The App PIN is 4 digits, for the one-time PIN and the device's own PIN.
const pinLength = 4;

/// Why the server would refuse [pin] as a new device PIN, or `null` if it
/// is fine: all one digit (1111), or a run (1234, 4321).
String? pinProblem(String pin) {
  if (!RegExp(r'^\d{4}$').hasMatch(pin)) {
    return 'Your PIN must be exactly $pinLength digits.';
  }
  final digits = pin.codeUnits;
  bool stepsBy(int step) {
    for (var i = 1; i < digits.length; i++) {
      if (digits[i] - digits[i - 1] != step) return false;
    }
    return true;
  }

  if (stepsBy(0) || stepsBy(1) || stepsBy(-1)) {
    return "That PIN is too easy to guess. Don't use one digit four times "
        'or a run like 1234.';
  }
  return null;
}

/// The signed-in account and this device's role and PIN status, or `null`
/// when signed out. AuthGate picks the screen from it.
///
/// Methods throw [AuthException] (or [ApiException]) for the caller to
/// show, so a failed attempt never kicks the app out of its current state.
class AuthNotifier extends AsyncNotifier<Account?> {
  AuthRepository get _repository => ref.read(authRepositoryProvider);

  /// While above 0, going to the background doesn't lock the app, e.g.
  /// while the system photo picker is open.
  int _keepUnlocked = 0;

  /// Coming back from another app that shows one of this app's files
  /// (see [keepUnlockedWhileAway]) asks for the PIN only after this long.
  static const awayLimit = Duration(minutes: 10);

  /// The other app takes a moment to come up after being asked to.
  static const _awayStartsWithin = Duration(seconds: 3);

  /// Going to the background before then is a trip to another app to see
  /// a file, which doesn't lock the app straight away.
  DateTime? _awayStartsBy;

  /// When such a trip started.
  DateTime? _awaySince;

  @override
  Future<Account?> build() async {
    final repository = ref.watch(authRepositoryProvider);
    listenSelf((before, now) {
      bool isOpen(AsyncValue<Account?>? auth) =>
          auth?.value?.canUseApp ?? false;
      if (isOpen(before) != isOpen(now)) {
        ref.read(appSessionProvider.notifier).next();
      }
    });
    // Any request can find the session revoked (back to sign-in), the
    // account suspended (back to the approval screen), the PIN needed, too
    // many wrong PINs, or this device not linked.
    final subscription = repository.authErrors.listen((error) async {
      try {
        await _onAuthError(error);
      } on Object catch (e) {
        debugPrint('Could not handle $error: $e');
      }
    });
    ref.onDispose(subscription.cancel);
    return repository.restoreSession();
  }

  Future<void> _onAuthError(ApiException error) async {
    if (error.isUnauthorized) {
      await _repository.clearLocalSession();
      state = const AsyncData(null);
    } else if (error.isAccountRestricted || error.isDeviceLinkRequired) {
      await refresh();
    } else if (error.isPinBlocked) {
      final until =
          error.blockedUntil ?? DateTime.now().add(const Duration(minutes: 15));
      _updateDevice((device) => device.copyWith(blockedUntil: until));
    } else if (error.isPinRequired) {
      final pinStatus = PinStatus.parse(error.body['pinStatus'] ?? error.code);
      if (pinStatus != null) {
        _updateDevice((device) => device.copyWith(pinStatus: pinStatus));
      }
    }
  }

  Future<void> sendCode(
    String phoneNumber, {
    SentCode? resend,
    required void Function(SentCode code) onCodeSent,
    required void Function(PhoneCredential credential) onVerified,
    required void Function(AuthException error) onFailed,
  }) => _repository.sendCode(
    phoneNumber,
    resend: resend,
    onCodeSent: onCodeSent,
    onVerified: onVerified,
    onFailed: onFailed,
  );

  PhoneCredential credentialFromCode(SentCode sent, String smsCode) =>
      _repository.credentialFromCode(sent, smsCode);

  Future<void> signIn(
    PhoneCredential credential, {
    SignUpDetails? signUp,
  }) async {
    final account = await _repository.signIn(credential, signUp: signUp);
    state = AsyncData(account);
  }

  /// Re-reads the account, e.g. to see whether it has been approved or
  /// linked.
  Future<void> refresh() async {
    if (state.value == null) return;
    _set(await _repository.refreshAccount());
  }

  /// Logs out on the server, which also unlinks this device, then
  /// forgets this phone's encryption keys and decrypted messages.
  ///
  /// The primary keeps its history keyring, so logging in again here
  /// needs no recovery code (MOBILE_INTEGRATION §3 "Logout"), unless
  /// [erasePhone]: "Log out and erase this phone", e.g. before selling it.
  Future<void> signOut({bool erasePhone = false}) async {
    ref.read(presenceHeartbeatProvider).cancel();
    final account = state.value;
    final e2ee = ref.read(e2eeRepositoryProvider);
    if (account != null && !erasePhone) {
      // Before logging out: it asks the server when the backup changed.
      try {
        await e2ee.keepKeyringThroughLogout(account);
      } on Object catch (e) {
        debugPrint('Could not keep the history keyring: $e');
      }
    }
    await _repository.signOut();
    state = const AsyncData(null);
    try {
      await ref.read(sessionStorageProvider).forgetLinkKey();
      await e2ee.wipe();
      if (erasePhone) {
        await e2ee.forgetKeptKeyrings();
        await ref.read(favouritesStoreProvider).forget();
        await resetLook(ref);
      }
      await ref.read(attachmentRepositoryProvider).wipe();
    } on Object catch (e) {
      debugPrint('Could not clear encryption state: $e');
    }
  }

  /// Another device or an admin signed this device out, or deleted the
  /// account (the `device_signed_out` and `account_deleted` pushes): the
  /// server has ended the session and deleted this device's keys, so
  /// everything local goes too, the kept history keyring included.
  Future<void> signedOutElsewhere() async {
    ref.read(presenceHeartbeatProvider).cancel();
    final userId = state.value?.user.id;
    await _repository.clearLocalSession();
    state = const AsyncData(null);
    try {
      final e2ee = ref.read(e2eeRepositoryProvider);
      await ref.read(sessionStorageProvider).forgetLinkKey();
      await e2ee.wipe();
      await e2ee.forgetKeptKeyrings(userId: userId);
      await ref.read(favouritesStoreProvider).forget(userId: userId);
      await ref.read(attachmentRepositoryProvider).wipe();
    } on Object catch (e) {
      debugPrint('Could not clear encryption state: $e');
    }
  }

  /// After a profile change.
  void updateUser(User user) {
    final account = state.value;
    if (account == null) return;
    state = AsyncData(account.copyWith(user: user));
  }

  /// Step 1 after approval: the PIN an admin texted.
  Future<void> enterOneTimePin(String pin) async {
    try {
      final next = await _repository.enterOneTimePin(pin);
      _updateDevice((device) => device.copyWith(pinStatus: next));
    } on AuthException catch (e) {
      if (e.code == 'pin_already_set') {
        _updateDevice((device) => device.copyWith(pinStatus: PinStatus.locked));
      }
      rethrow;
    }
  }

  /// Step 2: this device's own PIN. Unlocks the app.
  Future<void> createPin(String pin) async {
    try {
      _set(await _repository.createPin(pin));
    } on AuthException catch (e) {
      if (e.code == 'pin_already_set') {
        _updateDevice((device) => device.copyWith(pinStatus: PinStatus.locked));
      }
      rethrow;
    }
  }

  /// Every app open. A wrong PIN still "unlocks": the server then shows an
  /// empty app, and the app must never say the PIN was wrong.
  Future<void> unlock(String pin) async {
    state = AsyncData(await _repository.unlock(pin));
  }

  /// When the app goes to the background.
  Future<void> lock() async {
    // No longer typing, before the server locks: a locked device can't
    // say it (MOBILE_INTEGRATION §13).
    final notTyping = ref.read(typingSenderProvider).stop();
    final account = state.value;
    if (account == null ||
        account.device.pinStatus != PinStatus.unlocked ||
        _keepUnlocked > 0) {
      return;
    }
    final awayBy = _awayStartsBy;
    _awayStartsBy = null;
    if (awayBy != null && clock.now().isBefore(awayBy)) {
      _awaySince = clock.now();
      return;
    }
    // Offline before the server locks: a locked device can't say it.
    final offline = ref.read(presenceHeartbeatProvider).stop();
    // Locally first, so the app switcher shows the PIN screen.
    _updateDevice((device) => device.copyWith(pinStatus: PinStatus.locked));
    await offline;
    await notTyping;
    await _repository.lock();
  }

  /// The pause after too many wrong PINs is over: ask for the PIN again.
  void endPinBlock() => _updateDevice(
    (device) => device.copyWith(pinStatus: PinStatus.locked, clearBlock: true),
  );

  /// Runs [action] without locking if it takes the app to the background,
  /// e.g. the system photo picker.
  Future<T> keepUnlockedWhile<T>(Future<T> Function() action) async {
    _keepUnlocked++;
    try {
      return await action();
    } finally {
      _keepUnlocked--;
    }
  }

  /// Locks now if the app is in the background, e.g. when a call that kept
  /// it unlocked there ends.
  Future<void> lockIfAway() async {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == null || lifecycle == AppLifecycleState.resumed) return;
    await lock();
  }

  /// Runs [open], which shows a file in another app, e.g. a PDF reader.
  /// It returns as soon as that app is asked to start, so the user comes
  /// back much later: that doesn't ask for the PIN, unless they were away
  /// longer than [awayLimit].
  Future<T> keepUnlockedWhileAway<T>(Future<T> Function() open) async {
    _awaySince = null;
    _awayStartsBy = DateTime.utc(9999);
    try {
      return await open();
    } finally {
      if (_awaySince == null) {
        _awayStartsBy = clock.now().add(_awayStartsWithin);
      }
    }
  }

  /// When the app comes back from the background: locks now if a trip to
  /// another app (see [keepUnlockedWhileAway]) took too long.
  Future<void> cameBack() async {
    final since = _awaySince;
    _awaySince = null;
    _awayStartsBy = null;
    if (since != null && clock.now().difference(since) > awayLimit) {
      await lock();
    }
  }

  /// A pending device asks the primary to link it: returns the QR code.
  Future<DeviceLink> requestLink() => _repository.requestLink();

  Future<DeviceLink> checkLink(String linkId) => _repository.checkLink(linkId);

  /// A pending device without its primary or recovery code: become the
  /// primary, signing out every other device. Old messages can't be read.
  Future<void> startOver() async {
    final account = await _repository.startOver();
    await ref.read(e2eeRepositoryProvider).forgetHistory(account.user.id);
    _set(account);
  }

  /// Takes an account read from the server, keeping what only this app
  /// knows: a running PIN pause, and that it locked itself (a lock request
  /// can fail offline, so the server may still say unlocked).
  void _set(Account next) {
    final current = state.value?.device;
    var device = next.device;
    if (current != null) {
      if (current.isBlocked && !device.isBlocked) {
        device = device.copyWith(blockedUntil: current.blockedUntil);
      }
      if (current.pinStatus == PinStatus.locked &&
          device.pinStatus == PinStatus.unlocked) {
        device = device.copyWith(pinStatus: PinStatus.locked);
      }
    }
    state = AsyncData(next.copyWith(device: device));
  }

  void _updateDevice(DeviceStatus Function(DeviceStatus device) update) {
    final account = state.value;
    if (account == null) return;
    state = AsyncData(account.copyWith(device: update(account.device)));
  }
}

final authProvider = AsyncNotifierProvider<AuthNotifier, Account?>(
  AuthNotifier.new,
);

/// Another number each time the app is locked, unlocked, signed in or out.
/// What the app was told before that isn't for whoever uses it now: see
/// `UnlockedData`. A number, as locked and unlocked again looks the same as
/// before to someone who wasn't listening meanwhile.
class AppSession extends Notifier<int> {
  @override
  int build() => 0;

  void next() => state++;
}

final appSessionProvider = NotifierProvider<AppSession, int>(AppSession.new);

/// What a pending device does instead of being linked by its primary.
enum PendingChoice {
  /// Show the link QR code.
  link,

  /// Restore with the recovery code (MOBILE_INTEGRATION §5.9).
  restore,

  /// Start over without history.
  startOver,
}

/// A pending device chose to restore or start over instead of linking:
/// AuthGate then walks it through the one-time PIN and the new PIN first.
/// Resets whenever the device's role changes or the user signs out.
class PendingChoiceNotifier extends Notifier<PendingChoice> {
  @override
  PendingChoice build() {
    ref.watch(authProvider.select((auth) => auth.value?.device.role));
    return PendingChoice.link;
  }

  void choose(PendingChoice choice) => state = choice;

  void cancel() => state = PendingChoice.link;
}

final pendingChoiceProvider =
    NotifierProvider<PendingChoiceNotifier, PendingChoice>(
      PendingChoiceNotifier.new,
    );
