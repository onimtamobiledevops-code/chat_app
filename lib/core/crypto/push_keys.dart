import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider_foundation/path_provider_foundation.dart';

import 'vault.dart';

/// iOS: where the app leaves the Signal keys its Notification Service
/// Extension needs to show what a message says (MOBILE_INTEGRATION §12),
/// in the App Group they share. `null` on other phones, where the app
/// itself reads pushes.
///
/// ios/NotificationService/PushKeys.swift reads it: change them together.
JsonVault? pushKeysVault() => !Platform.isIOS
    ? null
    : EncryptedFileVault(
        'push-keys',
        folder: () async {
          final path = await PathProviderFoundation().getContainerPath(
            appGroupIdentifier: _appGroup,
          );
          if (path == null) throw StateError('No App Group $_appGroup');
          return Directory(path);
        },
        secureStorage: const FlutterSecureStorage(
          iOptions: IOSOptions(
            groupId: _appGroup,
            // Messages arrive while the phone is locked.
            accessibility: KeychainAccessibility.first_unlock_this_device,
          ),
        ),
      );

const _appGroup = 'group.com.ballys.chatApp';
