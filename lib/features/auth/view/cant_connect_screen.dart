import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../widgets/auth_layout.dart';

/// The app can't start: ChatWBee didn't answer, and there's no account
/// saved on this phone to start with (MOBILE_INTEGRATION §15 "Lost
/// connection"). It tries again by itself every [retryEvery], and on
/// Try again.
class CantConnectScreen extends ConsumerStatefulWidget {
  static const retryEvery = Duration(seconds: 5);

  const CantConnectScreen({super.key});

  @override
  ConsumerState<CantConnectScreen> createState() => _CantConnectScreenState();
}

class _CantConnectScreenState extends ConsumerState<CantConnectScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(CantConnectScreen.retryEvery, (_) => _retry());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _retry() {
    if (!mounted || ref.read(authProvider).isLoading) return;
    ref.invalidate(authProvider);
  }

  @override
  Widget build(BuildContext context) {
    final trying = ref.watch(authProvider.select((auth) => auth.isLoading));
    return AuthLayout(
      children: [
        const AuthIcon(Icons.cloud_off_rounded),
        const SizedBox(height: 24),
        const AuthHeading(
          title: "Can't connect right now",
          message:
              'Check your internet connection. ChatWBee keeps trying by '
              'itself.',
        ),
        const SizedBox(height: 28),
        FilledButton(
          onPressed: trying ? null : _retry,
          child: trying
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Try again'),
        ),
      ],
    );
  }
}
