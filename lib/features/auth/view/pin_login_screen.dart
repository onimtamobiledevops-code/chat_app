import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_logo.dart';
import '../providers/auth_provider.dart';
import '../providers/pin_provider.dart';
import '../widgets/code_input.dart';

/// Logs in on this phone with the PIN chosen after the SMS verification.
class PinLoginScreen extends ConsumerStatefulWidget {
  const PinLoginScreen({super.key});

  @override
  ConsumerState<PinLoginScreen> createState() => _PinLoginScreenState();
}

class _PinLoginScreenState extends ConsumerState<PinLoginScreen> {
  final _pin = TextEditingController();
  bool _checking = false;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _onChanged(String pin) {
    if (_error != null) setState(() => _error = null);
    if (pin.length == pinLength && !_checking) _logIn(pin);
  }

  Future<void> _logIn(String pin) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _checking = true);
    try {
      // On success AuthGate replaces this screen with the app.
      await ref.read(pinProvider.notifier).logIn(pin);
    } catch (e) {
      if (ref.read(authProvider).value == null) {
        // Too many wrong PINs signed out; this screen is about to be
        // replaced by the number screen, so tell the user there.
        messenger.showSnackBar(SnackBar(content: Text(e.toString())));
      } else if (mounted) {
        _pin.clear();
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _forgotPin() async {
    final verify = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Forgot your PIN?'),
        content: const Text(
          'Log in with your mobile number and an SMS code, '
          'then choose a new PIN.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (verify == true) await ref.read(authProvider.notifier).signOut();
  }

  /// Signs out, so AuthGate shows the mobile number screen.
  Future<void> _useDifferentNumber() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Use a different number?'),
        content: const Text(
          "You'll log out on this phone. To log in again, enter a mobile "
          'number and the SMS code, then choose a new PIN.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (confirmed == true) await ref.read(authProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).value?.user;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: AppLogo(markSize: 92, showName: true)),
                  const SizedBox(height: 28),
                  Text(
                    'Welcome back 👋',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Enter your $pinLength-digit PIN to log in',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.subtext, fontSize: 15),
                  ),
                  if (user != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      user.name == user.id
                          ? user.id
                          : '${user.name} · ${user.id}',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: context.subtext, fontSize: 13),
                    ),
                  ],
                  const SizedBox(height: 36),
                  CodeInput(
                    controller: _pin,
                    length: pinLength,
                    obscure: true,
                    autofocus: true,
                    hasError: _error != null,
                    onChanged: _onChanged,
                  ),
                  const SizedBox(height: 20),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 24),
                    child: _checking
                        ? const Center(
                            child: SizedBox.square(
                              dimension: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                              ),
                            ),
                          )
                        : _error != null
                        ? Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontWeight: FontWeight.w500,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(height: 20),
                  TextButton(
                    onPressed: _checking ? null : _forgotPin,
                    child: const Text('Forgot PIN?'),
                  ),
                  TextButton(
                    onPressed: _checking ? null : _useDifferentNumber,
                    child: const Text('Use a different number'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
