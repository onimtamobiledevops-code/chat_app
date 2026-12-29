import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';

/// One of the switches in Settings > Privacy (MOBILE_INTEGRATION §7
/// "Privacy settings"), by the server's name for it.
enum PrivacySwitch {
  lastSeen('hideLastSeen'),
  typing('hideTyping'),
  readReceipts('hideReadReceipts');

  const PrivacySwitch(this.key);

  final String key;
}

/// What the user hides. Both ways, like WhatsApp: hiding their own last
/// seen, typing or read ticks also hides everyone else's from them. Kept
/// on the server, so the same on every device.
@immutable
class PrivacySettings {
  final bool hideLastSeen;
  final bool hideTyping;
  final bool hideReadReceipts;

  const PrivacySettings({
    this.hideLastSeen = false,
    this.hideTyping = false,
    this.hideReadReceipts = false,
  });

  /// The server's `privacy` object. Nothing hidden where it doesn't say.
  factory PrivacySettings.fromJson(Map<String, dynamic>? json) =>
      PrivacySettings(
        hideLastSeen: json?[PrivacySwitch.lastSeen.key] == true,
        hideTyping: json?[PrivacySwitch.typing.key] == true,
        hideReadReceipts: json?[PrivacySwitch.readReceipts.key] == true,
      );

  bool hides(PrivacySwitch which) => switch (which) {
    PrivacySwitch.lastSeen => hideLastSeen,
    PrivacySwitch.typing => hideTyping,
    PrivacySwitch.readReceipts => hideReadReceipts,
  };

  PrivacySettings hiding(PrivacySwitch which, bool hide) => PrivacySettings(
    hideLastSeen: which == PrivacySwitch.lastSeen ? hide : hideLastSeen,
    hideTyping: which == PrivacySwitch.typing ? hide : hideTyping,
    hideReadReceipts: which == PrivacySwitch.readReceipts
        ? hide
        : hideReadReceipts,
  );

  @override
  bool operator ==(Object other) =>
      other is PrivacySettings &&
      other.hideLastSeen == hideLastSeen &&
      other.hideTyping == hideTyping &&
      other.hideReadReceipts == hideReadReceipts;

  @override
  int get hashCode => Object.hash(hideLastSeen, hideTyping, hideReadReceipts);

  @override
  String toString() =>
      'PrivacySettings(lastSeen: $hideLastSeen, typing: $hideTyping, '
      'readReceipts: $hideReadReceipts)';
}

/// The user's privacy switches on the server.
class PrivacyRepository {
  PrivacyRepository(this._api);

  final ApiClient _api;

  Future<PrivacySettings> load() async =>
      _read(await _api.get('/users/me/privacy')) ?? const PrivacySettings();

  /// Changes [which] alone. All of them as the server now has them, if it
  /// says.
  Future<PrivacySettings?> change(PrivacySwitch which, bool hide) async =>
      _read(await _api.put('/users/me/privacy', body: {which.key: hide}));

  static PrivacySettings? _read(Map<String, dynamic> body) =>
      switch (body['privacy']) {
        final Map<dynamic, dynamic> privacy => PrivacySettings.fromJson(
          privacy.cast(),
        ),
        _ => null,
      };
}

final privacyRepositoryProvider = Provider<PrivacyRepository>(
  (ref) => PrivacyRepository(ref.watch(apiClientProvider)),
);
