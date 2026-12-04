import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../providers/auth_provider.dart';
import '../widgets/auth_layout.dart';

/// After too many wrong PINs the server pauses this device: it doesn't
/// check any PIN until the pause ends, so there is no keypad here. Then
/// the unlock screen comes back.
class PinBlockedScreen extends ConsumerStatefulWidget {
  const PinBlockedScreen({super.key});

  @override
  ConsumerState<PinBlockedScreen> createState() => _PinBlockedScreenState();
}

class _PinBlockedScreenState extends ConsumerState<PinBlockedScreen> {
  Timer? _timer;
  Duration _left = Duration.zero;

  @override
  void initState() {
    super.initState();
    _left = _remaining();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Duration _remaining() {
    final until = ref.read(authProvider).value?.device.blockedUntil;
    return until?.difference(DateTime.now()) ?? Duration.zero;
  }

  void _tick() {
    final left = _remaining();
    if (left <= Duration.zero) {
      _timer?.cancel();
      // AuthGate then shows the unlock screen.
      ref.read(authProvider.notifier).endPinBlock();
      return;
    }
    if (mounted) setState(() => _left = left);
  }

  @override
  Widget build(BuildContext context) {
    final minutes = _left.inMinutes;
    final seconds = (_left.inSeconds % 60).toString().padLeft(2, '0');

    return AuthLayout(
      children: [
        AuthIcon(
          Icons.timer_outlined,
          color: Theme.of(context).colorScheme.error,
        ),
        const SizedBox(height: 24),
        const AuthHeading(
          title: 'Temporarily blocked',
          message:
              'Too many wrong PINs. You can try again when the timer runs out.',
        ),
        const SizedBox(height: 28),
        Text(
          '$minutes:$seconds',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 28),
        Text(
          'Forgot your PIN? Wait, or ask an admin to send you a new '
          'one-time PIN.',
          textAlign: TextAlign.center,
          style: TextStyle(color: context.subtext),
        ),
        const SizedBox(height: 20),
        TextButton(
          onPressed: () => confirmLogOut(context, ref),
          child: const Text('Log out'),
        ),
      ],
    );
  }
}
