import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;

import '../../../data/models/models.dart';
import '../../blocks/providers/blocks_provider.dart';
import '../../calls/providers/call_history_provider.dart';
import '../../chats/providers/chats_provider.dart';
import '../../chats/providers/disappearing_provider.dart';
import '../../contacts/providers/contacts_provider.dart';
import '../../encryption/view/e2ee_gate.dart';
import '../../encryption/view/recovery_code_entry_screen.dart';
import '../../presence/presence_heartbeat.dart';
import '../../push/push_handler.dart';
import '../../share_in/shared_in.dart';
import '../../status/providers/statuses_provider.dart';
import '../providers/auth_provider.dart';
import 'account_status_screen.dart';
import 'create_pin_screen.dart';
import 'link_device_screen.dart';
import 'login_screen.dart';
import 'one_time_pin_screen.dart';
import 'pin_blocked_screen.dart';
import 'pin_login_screen.dart';
import 'start_over_screen.dart';
import '../../../core/network/api_client.dart';
import 'cant_connect_screen.dart';

/// Picks the screen for the auth state, in the order the ChatWBee guide
/// gives:
/// 1. no session: [LoginScreen] (mobile number + SMS code, or sign-up)
/// 2. account not approved: [AccountStatusScreen]
/// 3. another phone is the primary: [LinkDeviceScreen], unless the user
///    chose to restore with the recovery code or start over
/// 4. too many wrong PINs: [PinBlockedScreen]
/// 5. the App PIN steps: [OneTimePinScreen], [CreatePinScreen], then
///    [PinLoginScreen] on every app open
/// 6. unlocked: [E2eeGate] (encryption keys and history, then the chats);
///    for a pending device, [RecoveryCodeEntryScreen] or [StartOverScreen]
///
/// Also shows the user online while the app is unlocked in the foreground
/// ([PresenceHeartbeat]), locks it whenever it goes to the background, and
/// keeps the push token registered while signed in.
class AuthGate extends ConsumerStatefulWidget {
  const AuthGate({super.key});

  @override
  ConsumerState<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends ConsumerState<AuthGate> {
  static const _loading = Scaffold(
    key: ValueKey('loading'),
    body: Center(child: CircularProgressIndicator()),
  );

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _onHide, onShow: _onShow);
    // Online from unlocking until locked or logged out.
    ref.listenManual(
      authProvider.select((auth) => auth.value?.canUseApp ?? false),
      (_, open) {
        final heartbeat = ref.read(presenceHeartbeatProvider);
        open ? heartbeat.start() : heartbeat.cancel();
        // Started once the chats show (E2eeGate).
        if (!open) ref.read(contactsSyncProvider).stop();
        // What disappeared while the app was closed or locked.
        if (open) unawaited(ref.read(disappearingProvider).sweep());
      },
      fireImmediately: true,
    );
    // Once the others listening to it know as well.
    ref.listenManual(appSessionProvider, (_, _) => scheduleMicrotask(_forget));
    // For as long as the app runs. Listened to, not watched: a watch is
    // paused while another screen covers this one (Settings, Blocked
    // users...), so a change meanwhile, e.g. realtime stopping on locking,
    // waited and came in the middle of the build that uncovers it, which
    // Riverpod refuses.
    ref.listenManual(pushHandlerProvider, (_, _) {});
    ref.listenManual(callSignalsProvider, (_, _) {});
    ref.listenManual(disappearingProvider, (_, _) {});
    // What other apps share, for the chat list to send (HomeScreen).
    ref.listenManual(shareIntakeProvider, (_, _) {});
  }

  /// Forgets what the app was told before it was locked or unlocked
  /// (UnlockedData), before the next frame: left to the next screen that
  /// shows it, they'd change while widgets are being built, which Flutter
  /// forbids.
  void _forget() {
    if (!mounted) return;
    for (final data in <ProviderBase<Object?>>[
      chatsProvider,
      filteredChatsProvider,
      hiddenChatsProvider,
      callHistoryProvider,
      statusesProvider,
      blockedUsersProvider,
    ]) {
      if (ref.exists(data)) ref.read(data);
    }
  }

  /// Back from a picker or another app showing a file, the app may still
  /// be unlocked (AuthNotifier.keepUnlockedWhileAway).
  Future<void> _onShow() async {
    await ref.read(authProvider.notifier).cameBack();
    if (!mounted || !(ref.read(authProvider).value?.canUseApp ?? false)) {
      return;
    }
    ref.read(presenceHeartbeatProvider).start();
  }

  /// Offline even when the app stays unlocked, e.g. behind the photo
  /// picker or during a call.
  void _onHide() {
    unawaited(ref.read(presenceHeartbeatProvider).stop());
    ref.read(authProvider.notifier).lock();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Leaving the app (locked, logged out, suspended...) also closes the
    // chats, settings and dialogs opened on top of it, and what they said
    // at the bottom.
    ref.listen(authProvider.select((auth) => auth.value?.canUseApp ?? false), (
      wasOpen,
      isOpen,
    ) {
      if (wasOpen == true && !isOpen) {
        ScaffoldMessenger.maybeOf(context)
          ?..clearSnackBars()
          ..removeCurrentSnackBar();
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    });

    final auth = ref.watch(authProvider);
    final choice = ref.watch(pendingChoiceProvider);

    return auth.when(
      data: (account) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: _screenFor(account, choice: choice),
      ),
      loading: () => _loading,
      // The server didn't answer, and there's no saved account to start
      // with. It keeps showing while it tries again.
      error: (e, _) => e is ApiException
          ? const CantConnectScreen(key: ValueKey('cant-connect'))
          : const LoginScreen(),
    );
  }

  static Widget _screenFor(Account? account, {required PendingChoice choice}) {
    if (account == null) return const LoginScreen(key: ValueKey('login'));
    if (!account.isApproved) {
      return const AccountStatusScreen(key: ValueKey('status'));
    }

    final device = account.device;
    final pending = device.role == DeviceRole.pending;
    if (pending && choice == PendingChoice.link) {
      return const LinkDeviceScreen(key: ValueKey('link'));
    }
    if (device.isBlocked) {
      return const PinBlockedScreen(key: ValueKey('pin-blocked'));
    }
    return switch (device.pinStatus) {
      PinStatus.oneTimePinRequired => const OneTimePinScreen(
        key: ValueKey('pin-one-time'),
      ),
      PinStatus.createPin => const CreatePinScreen(key: ValueKey('pin-new')),
      PinStatus.locked => const PinLoginScreen(key: ValueKey('pin')),
      PinStatus.unlocked || PinStatus.notRequired => switch ((
        pending,
        choice,
      )) {
        (false, _) => const E2eeGate(key: ValueKey('e2ee')),
        (true, PendingChoice.restore) => const RecoveryCodeEntryScreen(
          key: ValueKey('restore'),
          mode: RecoveryMode.restore,
        ),
        (true, _) => const StartOverScreen(key: ValueKey('start-over')),
      },
    };
  }
}
