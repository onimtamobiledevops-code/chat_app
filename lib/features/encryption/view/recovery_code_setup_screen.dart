import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/history_crypto.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/repositories/e2ee_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/widgets/auth_layout.dart';
import '../providers/e2ee_provider.dart';

/// Shows a new recovery code and uses it once the user has saved it
/// (MOBILE_INTEGRATION §5.9 "Setting up history").
///
/// The code is never stored or sent: only keys derived from it.
/// [changing]: replace the code from Settings instead of a first setup.
class RecoveryCodeSetupScreen extends ConsumerStatefulWidget {
  final bool changing;

  const RecoveryCodeSetupScreen({super.key, this.changing = false});

  @override
  ConsumerState<RecoveryCodeSetupScreen> createState() =>
      _RecoveryCodeSetupScreenState();
}

class _RecoveryCodeSetupScreenState
    extends ConsumerState<RecoveryCodeSetupScreen> {
  final _code = RecoveryCode.generate();

  bool _saving = false;
  String? _error;

  List<String> get _groups => RecoveryCode.format(_code).split('-');

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.changing) {
        final account = ref.read(authProvider).value;
        if (account == null) return;
        await ref
            .read(e2eeRepositoryProvider)
            .changeRecoveryCode(account, _code);
        if (!mounted) return;
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Recovery code changed. The old code no longer works.',
            ),
          ),
        );
      } else {
        // AuthGate opens the chats once history is set up.
        await ref.read(e2eeProvider.notifier).setUpHistory(_code);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = AuthLayout(
      children: [
        if (widget.changing)
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              tooltip: 'Back',
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
          ),
        const AuthIcon(Icons.key_rounded),
        const SizedBox(height: 24),
        AuthHeading(
          title: widget.changing
              ? 'Your new recovery code'
              : 'Write down your recovery code',
          message:
              "You'll need it to read your messages on a new phone if you "
              'lose this one. Nobody else has it, not even ChatWBee.',
        ),
        const SizedBox(height: 28),
        _CodeCard(groups: _groups),
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: RecoveryCode.format(_code)));
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Recovery code copied')),
            );
          },
          icon: const Icon(Icons.copy_rounded, size: 18),
          label: const Text('Copy'),
        ),
        const SizedBox(height: 8),
        StatusLine(loading: _saving, error: _error),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _saving ? null : _save,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          child: Text(
            widget.changing ? 'Change recovery code' : "I've written it down",
          ),
        ),
        if (!widget.changing) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: _saving ? null : () => confirmLogOut(context, ref),
            child: const Text('Log out'),
          ),
        ],
      ],
    );
    if (!widget.changing) return body;
    return PopScope(canPop: !_saving, child: body);
  }
}

class _CodeCard extends StatelessWidget {
  final List<String> groups;

  const _CodeCard({required this.groups});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontFamily: 'monospace',
      fontSize: 22,
      fontWeight: FontWeight.w600,
      letterSpacing: 3,
      color: Theme.of(context).colorScheme.onSurface,
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      decoration: BoxDecoration(
        color: context.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3),
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 18,
        runSpacing: 14,
        children: [
          for (var i = 0; i < groups.length; i++)
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${i + 1}',
                  style: TextStyle(color: context.subtext, fontSize: 11),
                ),
                Text(groups[i], style: style),
              ],
            ),
        ],
      ),
    );
  }
}
