import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../providers/auth_provider.dart';
import '../widgets/auth_layout.dart';

/// Shown on a pending device: this number already has a primary phone,
/// which must link this one by scanning a QR code (like WhatsApp's linked
/// devices). Once linked, the user creates this device's PIN.
///
/// Without the primary, the recovery code (or starting over) makes this
/// phone the primary instead, after the one-time PIN from an admin.
class LinkDeviceScreen extends ConsumerStatefulWidget {
  const LinkDeviceScreen({super.key});

  @override
  ConsumerState<LinkDeviceScreen> createState() => _LinkDeviceScreenState();
}

class _LinkDeviceScreenState extends ConsumerState<LinkDeviceScreen> {
  static const _pollEvery = Duration(seconds: 3);

  DeviceLink? _link;
  bool _requesting = false;
  bool _checking = false;
  String? _error;

  /// Set when the primary declined or the code ran out.
  LinkStatus? _ended;
  Duration _left = Duration.zero;
  Timer? _poll;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _requestLink();
  }

  @override
  void dispose() {
    _stopTimers();
    super.dispose();
  }

  void _stopTimers() {
    _poll?.cancel();
    _clock?.cancel();
  }

  Future<void> _requestLink() async {
    _stopTimers();
    setState(() {
      _requesting = true;
      _error = null;
      _ended = null;
      _link = null;
    });
    final notifier = ref.read(authProvider.notifier);
    try {
      final link = await notifier.requestLink();
      if (!mounted) return;
      setState(() => _link = link);
      _updateClock();
      _poll = Timer.periodic(_pollEvery, (_) => _check());
      _clock = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _updateClock(),
      );
    } on ApiException catch (e) {
      if (e.statusCode == 409) {
        // This is the primary after all: AuthGate moves on.
        await notifier.refresh();
      } else if (!e.changesAuthState && mounted) {
        setState(() => _error = e.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  Future<void> _check() async {
    final link = _link;
    if (link == null || _checking) return;
    _checking = true;
    try {
      final current = await ref
          .read(authProvider.notifier)
          .checkLink(link.linkId);
      if (!mounted) return;
      switch (current.status) {
        case LinkStatus.approved:
          // The device is now linked: AuthGate moves on to "Create your
          // PIN". Keep polling in case the refresh fails.
          await ref.read(authProvider.notifier).refresh();
        case LinkStatus.rejected || LinkStatus.expired:
          _end(current.status);
        case LinkStatus.pending:
          break;
      }
    } on Object catch (e) {
      // Offline for a moment: try again on the next tick.
      debugPrint('Link check failed: $e');
    } finally {
      _checking = false;
    }
  }

  void _updateClock() {
    final expiresAt = _link?.expiresAt;
    if (expiresAt == null || !mounted) return;
    final left = expiresAt.difference(DateTime.now());
    if (left <= Duration.zero) {
      _end(LinkStatus.expired);
    } else {
      setState(() => _left = left);
    }
  }

  void _end(LinkStatus status) {
    _stopTimers();
    if (mounted) setState(() => _ended = status);
  }

  Future<void> _cantLink() async {
    final choice = await showDialog<PendingChoice>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Can't use your primary phone?"),
        content: const Text(
          'You can make this phone your primary phone instead. You will need '
          'a one-time PIN from an admin, and your other devices will be '
          'signed out.\n\n'
          'With your recovery code, your old messages come back. Without it, '
          "they can't be shown on any device.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(PendingChoice.startOver),
            child: const Text('Start over'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(PendingChoice.restore),
            child: const Text('Use recovery code'),
          ),
        ],
      ),
    );
    // AuthGate then shows the one-time PIN screen.
    if (choice != null) ref.read(pendingChoiceProvider.notifier).choose(choice);
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).value?.user;

    return AuthLayout(
      children: [
        const AuthIcon(Icons.qr_code_2_rounded),
        const SizedBox(height: 24),
        AuthHeading(
          title: 'Link this phone',
          message:
              '${user?.id ?? 'This number'} is already used on another phone. '
              'Open ChatWBee on your primary phone, go to Linked devices → '
              'Link a device, and scan this code.',
        ),
        const SizedBox(height: 28),
        Center(child: _qrCode()),
        const SizedBox(height: 16),
        if (_error != null) ...[
          StatusLine(loading: false, error: _error),
          const SizedBox(height: 8),
          Center(
            child: FilledButton.icon(
              onPressed: _requesting ? null : _requestLink,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ),
        ] else if (_link != null && _ended == null)
          Text(
            'Code expires in ${_left.inMinutes}:'
            '${(_left.inSeconds % 60).toString().padLeft(2, '0')}',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.subtext),
          ),
        const SizedBox(height: 28),
        TextButton(
          onPressed: _requesting ? null : _cantLink,
          child: const Text("Can't use your primary phone?"),
        ),
        TextButton(
          onPressed: () => confirmLogOut(context, ref),
          child: const Text('Log out'),
        ),
      ],
    );
  }

  Widget _qrCode() {
    final link = _link;
    final ended = _ended;
    const size = 220.0;

    final Widget content;
    if (ended != null) {
      content = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            ended == LinkStatus.rejected
                ? 'Linking was declined.'
                : 'This code has expired.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.black87,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _requestLink,
            child: const Text('Show a new code'),
          ),
        ],
      );
    } else if (link == null || link.qrCode.isEmpty) {
      content = Center(
        child: _requesting
            ? const CircularProgressIndicator()
            : const Icon(
                Icons.qr_code_2_rounded,
                size: 64,
                color: Colors.black26,
              ),
      );
    } else {
      content = QrImageView(
        data: link.qrCode,
        size: size,
        padding: EdgeInsets.zero,
        backgroundColor: Colors.white,
        semanticsLabel: 'Link QR code',
      );
    }

    // Always dark on white, so the code scans in dark mode too.
    return Container(
      width: size + 32,
      height: size + 32,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.black12),
      ),
      child: content,
    );
  }
}
