import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/devices_repository.dart';
import '../../../data/repositories/e2ee_repository.dart';
import '../../auth/providers/auth_provider.dart';
import '../../encryption/providers/e2ee_provider.dart';

/// The signed-in user's devices, primary first.
final devicesProvider = FutureProvider.autoDispose<List<DeviceInfo>>(
  (ref) => ref.watch(devicesRepositoryProvider).devices(),
);

/// The primary's side of linking (MOBILE_INTEGRATION §4 "On the primary").
class LinkingController {
  LinkingController(this._ref);

  final Ref _ref;

  DevicesRepository get _devices => _ref.read(devicesRepositoryProvider);

  /// The request behind a scanned code. Throws if the server's key isn't
  /// exactly the QR code's: nothing is ever sealed to another key.
  Future<LinkRequest> review(LinkQrCode code) async {
    final request = await _devices.linkRequest(code.linkId);
    if (!code.matches(request.publicKey)) {
      throw const LinkingException(
        "This code doesn't match the device's request. Show a new code on "
        'the other device and scan it again.',
      );
    }
    return switch (request.status) {
      LinkStatus.pending => request,
      LinkStatus.expired => throw const LinkingException(
        'This code has expired. Show a new code on the other device.',
      ),
      LinkStatus.approved => throw const LinkingException(
        'This device is already linked.',
      ),
      LinkStatus.rejected => throw const LinkingException(
        'This request was declined. Show a new code on the other device.',
      ),
    };
  }

  /// Links the device, sealing the history keyring to the QR code's key.
  Future<void> approve(LinkQrCode code, LinkRequest request) async {
    final account = _ref.read(authProvider).value;
    final signalDeviceId = request.device.signalDeviceId;
    if (account == null) return;
    if (signalDeviceId == null) {
      throw const LinkingException("This device can't be linked yet.");
    }
    final e2ee = _ref.read(e2eeRepositoryProvider);
    final keyring = await e2ee.keyringForLink(
      account,
      signalDeviceId: signalDeviceId,
      linkPublicKey: code.publicKey,
    );
    try {
      await _devices.approve(code, keyring: keyring);
    } on ApiException catch (e) {
      // Ten minutes went by while deciding (MOBILE_INTEGRATION §15).
      if (e.statusCode == 410) {
        throw const LinkingException(
          'This code has expired. Show a new code on the other device.',
        );
      }
      rethrow;
    }
    await e2ee.rememberLinkedDevice(
      account,
      signalDeviceId: signalDeviceId,
      linkPublicKey: code.publicKey,
    );
    e2ee.forgetChatDevices();
    _ref.invalidate(devicesProvider);
  }

  Future<void> reject(String linkId) async {
    await _devices.reject(linkId);
  }

  /// Signs another device out (primary only). The server then asks this
  /// phone for a new history key, so the removed device can't read
  /// anything sent afterwards.
  Future<void> remove(DeviceInfo device) async {
    await _devices.remove(device.deviceId);
    _ref.read(e2eeRepositoryProvider).forgetChatDevices();
    _ref.invalidate(devicesProvider);
    await _ref.read(e2eeProvider.notifier).check();
  }

  /// Takes a device that already logged out off the list.
  Future<void> forget(DeviceInfo device) async {
    await _devices.remove(device.deviceId);
    _ref.invalidate(devicesProvider);
  }
}

class LinkingException implements Exception {
  final String message;

  const LinkingException(this.message);

  @override
  String toString() => message;
}

final linkingControllerProvider = Provider<LinkingController>(
  LinkingController.new,
);
