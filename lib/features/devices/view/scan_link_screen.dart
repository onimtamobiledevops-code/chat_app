import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/devices_repository.dart';
import '../providers/devices_provider.dart';

/// The primary scans the QR code a new device shows, checks the request,
/// and links it (MOBILE_INTEGRATION §4, steps 5–8). Pops `true` once
/// linked.
class ScanLinkScreen extends ConsumerStatefulWidget {
  const ScanLinkScreen({super.key});

  @override
  ConsumerState<ScanLinkScreen> createState() => _ScanLinkScreenState();
}

class _ScanLinkScreenState extends ConsumerState<ScanLinkScreen> {
  final _scanner = MobileScannerController(formats: [BarcodeFormat.qrCode]);

  /// Set while a scanned code is being checked or decided on.
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy) return;
    final text = capture.barcodes
        .map((barcode) => barcode.rawValue)
        .whereType<String>()
        .firstOrNull;
    if (text == null) return;
    final code = LinkQrCode.parse(text);
    if (code == null) {
      setState(() => _message = "That isn't a ChatWBee link code.");
      return;
    }

    setState(() {
      _busy = true;
      _message = null;
    });
    final linking = ref.read(linkingControllerProvider);
    try {
      final request = await linking.review(code);
      if (!mounted) return;
      final approve = await _confirm(request);
      if (!mounted) return;
      if (approve == null) {
        // Closed without deciding: scan again.
        setState(() => _busy = false);
        return;
      }
      if (approve) {
        await linking.approve(code, request);
        if (mounted) Navigator.of(context).pop(true);
      } else {
        await linking.reject(code.linkId);
        if (mounted) Navigator.of(context).pop(false);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _message = e.toString();
        });
      }
    }
  }

  Future<bool?> _confirm(LinkRequest request) => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(_platformIcon(request.device.platform)),
      title: const Text('Link this device?'),
      content: Text(
        '${request.device.label} will get your chats and can read your '
        "message history. Only link devices that are yours and you're "
        'holding now.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Decline'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Link device'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Link a device')),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                MobileScanner(
                  controller: _scanner,
                  onDetect: _onDetect,
                  errorBuilder: (context, error) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        error.errorCode ==
                                MobileScannerErrorCode.permissionDenied
                            ? 'Allow camera access in Settings to scan the '
                                  'code.'
                            : "The camera couldn't start.",
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
                Center(
                  child: Container(
                    width: 240,
                    height: 240,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white, width: 3),
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                ),
                if (_busy)
                  const ColoredBox(
                    color: Colors.black45,
                    child: Center(child: CircularProgressIndicator()),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
              child: Text(
                _message ??
                    'On the other device, open ChatWBee and sign in with your '
                        'number. Then scan the code it shows.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _message != null
                      ? Theme.of(context).colorScheme.error
                      : context.subtext,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

IconData _platformIcon(String platform) => switch (platform) {
  'android' => Icons.phone_android_rounded,
  'ios' => Icons.phone_iphone_rounded,
  'web' => Icons.language_rounded,
  _ => Icons.devices_other_rounded,
};
