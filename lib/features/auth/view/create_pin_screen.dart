import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../providers/auth_provider.dart';
import '../providers/pin_provider.dart';
import '../widgets/code_input.dart';

/// Shown right after the number is verified by SMS. The PIN chosen here
/// logs in on this phone from then on.
class CreatePinScreen extends ConsumerStatefulWidget {
  const CreatePinScreen({super.key});

  @override
  ConsumerState<CreatePinScreen> createState() => _CreatePinScreenState();
}

class _CreatePinScreenState extends ConsumerState<CreatePinScreen> {
  final _pin = TextEditingController();

  /// The PIN from the first step, while the user types it again.
  String? _firstPin;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _onChanged(String pin) {
    if (_error != null) setState(() => _error = null);
    if (pin.length < pinLength || _saving) return;

    if (_firstPin == null) {
      _pin.clear();
      setState(() => _firstPin = pin);
    } else if (pin != _firstPin) {
      _pin.clear();
      setState(() {
        _firstPin = null;
        _error = 'PINs do not match. Please try again.';
      });
    } else {
      _save(pin);
    }
  }

  Future<void> _save(String pin) async {
    setState(() => _saving = true);
    try {
      // AuthGate then moves on to the app.
      await ref.read(pinProvider.notifier).create(pin);
    } catch (e) {
      if (!mounted) return;
      _pin.clear();
      setState(() {
        _firstPin = null;
        _error = e.toString();
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _startOver() {
    _pin.clear();
    setState(() {
      _firstPin = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final confirming = _firstPin != null;
    final scheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !confirming,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _startOver();
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.lock_outline_rounded,
                          size: 40,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      confirming ? 'Confirm your PIN' : 'Create a PIN',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      confirming
                          ? 'Enter the same PIN again.'
                          : "Choose a $pinLength-digit PIN. You'll use it to "
                                'log in on this phone.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: context.subtext, fontSize: 15),
                    ),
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
                    _StatusLine(loading: _saving, error: _error),
                    const SizedBox(height: 20),
                    if (confirming)
                      TextButton(
                        onPressed: _saving ? null : _startOver,
                        child: const Text('Start over'),
                      ),
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () => ref.read(authProvider.notifier).signOut(),
                      child: const Text('Use a different number'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A spinner while working, otherwise the error (if any).
class _StatusLine extends StatelessWidget {
  final bool loading;
  final String? error;

  const _StatusLine({required this.loading, required this.error});

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 24),
      child: loading
          ? const Center(
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            )
          : error != null
          ? Text(
              error!,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w500,
              ),
            )
          : null,
    );
  }
}
