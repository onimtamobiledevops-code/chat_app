import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../chats/view/home_screen.dart';
import '../providers/auth_provider.dart';
import '../providers/pin_provider.dart';
import 'account_status_screen.dart';
import 'create_pin_screen.dart';
import 'login_screen.dart';
import 'pin_login_screen.dart';

/// Picks the screen for the auth state:
/// - no session: [LoginScreen] (mobile number + SMS code, or sign-up)
/// - just verified by SMS: [CreatePinScreen]
/// - app opened with a saved session: [PinLoginScreen]
/// - logged in: [AccountStatusScreen] until an admin approves the account,
///   then [HomeScreen]
class AuthGate extends ConsumerWidget {
  const AuthGate({super.key});

  static const _loading = Scaffold(
    key: ValueKey('loading'),
    body: Center(child: CircularProgressIndicator()),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);

    return auth.when(
      data: (account) {
        final Widget screen;
        if (account == null) {
          screen = const LoginScreen(key: ValueKey('login'));
        } else {
          final pin = ref.watch(pinProvider);
          screen = switch (pin.isLoading ? null : pin.value) {
            null => _loading,
            PinStatus.notSet => const CreatePinScreen(key: ValueKey('pin-new')),
            PinStatus.locked => const PinLoginScreen(key: ValueKey('pin')),
            PinStatus.unlocked =>
              account.isApproved
                  ? const HomeScreen(key: ValueKey('home'))
                  : const AccountStatusScreen(key: ValueKey('status')),
          };
        }
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: screen,
        );
      },
      loading: () => _loading,
      error: (_, _) => const LoginScreen(),
    );
  }
}
