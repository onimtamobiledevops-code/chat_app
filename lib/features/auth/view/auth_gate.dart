import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../chats/view/home_screen.dart';
import '../providers/auth_provider.dart';
import 'account_status_screen.dart';
import 'create_pin_screen.dart';
import 'link_device_screen.dart';
import 'login_screen.dart';
import 'one_time_pin_screen.dart';
import 'pin_blocked_screen.dart';
import 'pin_login_screen.dart';
import 'start_over_screen.dart';

/// Picks the screen for the auth state, in the order the ChatWBee guide
/// gives:
/// 1. no session: [LoginScreen] (mobile number + SMS code, or sign-up)
/// 2. account not approved: [AccountStatusScreen]
/// 3. another phone is the primary: [LinkDeviceScreen], unless the user
///    chose to start over
/// 4. too many wrong PINs: [PinBlockedScreen]
/// 5. the App PIN steps: [OneTimePinScreen], [CreatePinScreen], then
///    [PinLoginScreen] on every app open
/// 6. unlocked: [HomeScreen] ([StartOverScreen] for a pending device)
///
/// Also locks the app whenever it goes to the background.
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
    _lifecycle = AppLifecycleListener(
      onHide: () => ref.read(authProvider.notifier).lock(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Leaving the app (locked, logged out, suspended...) also closes the
    // chats, settings and dialogs opened on top of it.
    ref.listen(authProvider.select((auth) => auth.value?.canUseApp ?? false), (
      wasOpen,
      isOpen,
    ) {
      if (wasOpen == true && !isOpen) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    });

    final auth = ref.watch(authProvider);
    final startingOver = ref.watch(startOverProvider);

    return auth.when(
      data: (account) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: _screenFor(account, startingOver: startingOver),
      ),
      loading: () => _loading,
      error: (_, _) => const LoginScreen(),
    );
  }

  static Widget _screenFor(Account? account, {required bool startingOver}) {
    if (account == null) return const LoginScreen(key: ValueKey('login'));
    if (!account.isApproved) {
      return const AccountStatusScreen(key: ValueKey('status'));
    }

    final device = account.device;
    final pending = device.role == DeviceRole.pending;
    if (pending && !startingOver) {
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
      PinStatus.unlocked || PinStatus.notRequired =>
        pending
            ? const StartOverScreen(key: ValueKey('start-over'))
            : const HomeScreen(key: ValueKey('home')),
    };
  }
}
