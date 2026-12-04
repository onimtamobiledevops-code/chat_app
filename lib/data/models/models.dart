import 'dart:typed_data';

class User {
  /// For ChatWBee users this is the phone number in E.164 format,
  /// e.g. `+94771234567`.
  final String id;
  final String name;
  final bool isOnline;
  final String? about;
  final String? photoUrl;
  final Uint8List? photoBytes;

  const User({
    required this.id,
    required this.name,
    this.isOnline = false,
    this.about,
    this.photoUrl,
    this.photoBytes,
  });

  /// Reads a ChatWBee user object. Users without a name show their number.
  factory User.fromJson(Map<String, dynamic> json) {
    final id = (json['userId'] ?? json['id'] ?? json['phoneNumber']) as String;
    final name = (json['name'] as String?)?.trim() ?? '';
    return User(
      id: id,
      name: name.isEmpty ? id : name,
      isOnline: json['isOnline'] == true,
      about: json['about'] as String?,
      photoUrl: json['profileImageUrl'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'userId': id,
    'name': name,
    'isOnline': isOnline,
    'about': about,
    'profileImageUrl': photoUrl,
  };

  User copyWith({
    String? name,
    String? about,
    String? photoUrl,
    bool? isOnline,
  }) => User(
    id: id,
    name: name ?? this.name,
    isOnline: isOnline ?? this.isOnline,
    about: about ?? this.about,
    photoUrl: photoUrl ?? this.photoUrl,
    photoBytes: photoBytes,
  );

  String get initials {
    final words = name
        .split(RegExp(r'\s+'))
        .where(
          (word) =>
              word.isNotEmpty &&
              RegExp(r'\p{L}', unicode: true).hasMatch(word[0]),
        )
        .toList();
    if (words.isEmpty) return '#';
    if (words.length == 1) return words.first[0].toUpperCase();
    return (words[0][0] + words[1][0]).toUpperCase();
  }
}

/// Only [approved] accounts can use the app. New numbers start as [pending]
/// until an administrator reviews them.
enum AccountStatus {
  pending,
  approved,
  rejected,
  suspended;

  static AccountStatus parse(Object? value) => values.firstWhere(
    (status) => status.name == value,
    orElse: () => pending,
  );
}

/// Like WhatsApp's linked devices: the first phone on an account is the
/// [primary]. Any other device that signs in is [pending] until the primary
/// links it by scanning a QR code; then it is [linked].
enum DeviceRole {
  primary,
  linked,
  pending;

  /// Servers that predate linking send no role: treat the device as primary.
  static DeviceRole parse(Object? value) =>
      values.firstWhere((role) => role.name == value, orElse: () => primary);
}

/// Where this device is in the App PIN steps. The PIN lives on the server
/// and belongs to the device, not the account.
enum PinStatus {
  /// Enter the one-time PIN an admin texted.
  oneTimePinRequired('one_time_pin_required'),

  /// Choose this device's own PIN.
  createPin('create_pin'),

  /// Enter the PIN to unlock.
  locked('locked'),
  unlocked('unlocked'),

  /// An admin has turned the PIN off.
  notRequired('not_required');

  const PinStatus(this.apiName);

  final String apiName;

  /// Also reads the `code` of a PIN error, e.g. `pin_required`.
  static PinStatus? parse(Object? value) => switch (value) {
    'pin_required' => locked,
    'pin_setup_required' => createPin,
    _ => values.where((status) => status.apiName == value).firstOrNull,
  };

  bool get isUnlocked => this == unlocked || this == notRequired;
}

/// This device as the server sees it.
class DeviceStatus {
  final int? signalDeviceId;
  final DeviceRole role;
  final PinStatus pinStatus;

  /// Whether this device has uploaded its Signal keys.
  final bool hasKeys;

  /// Set after too many wrong PINs: the PIN isn't checked until then.
  final DateTime? blockedUntil;

  const DeviceStatus({
    this.signalDeviceId,
    this.role = DeviceRole.primary,
    this.pinStatus = PinStatus.locked,
    this.hasKeys = false,
    this.blockedUntil,
  });

  /// Reads the `device` object of `/auth/verify`, `/users/me` or
  /// `/auth/unlock`. Missing fields keep the values of [previous].
  factory DeviceStatus.fromJson(
    Map<String, dynamic>? json, {
    Object? pinStatus,
    DeviceStatus previous = const DeviceStatus(),
  }) {
    json ??= const {};
    return DeviceStatus(
      signalDeviceId:
          (json['signalDeviceId'] as num?)?.toInt() ?? previous.signalDeviceId,
      role: json.containsKey('role')
          ? DeviceRole.parse(json['role'])
          : previous.role,
      pinStatus:
          PinStatus.parse(pinStatus ?? json['pinStatus']) ?? previous.pinStatus,
      hasKeys: json['hasKeys'] as bool? ?? previous.hasKeys,
    );
  }

  bool get isBlocked =>
      blockedUntil != null && blockedUntil!.isAfter(DateTime.now());

  DeviceStatus copyWith({
    DeviceRole? role,
    PinStatus? pinStatus,
    DateTime? blockedUntil,
    bool clearBlock = false,
  }) => DeviceStatus(
    signalDeviceId: signalDeviceId,
    role: role ?? this.role,
    pinStatus: pinStatus ?? this.pinStatus,
    hasKeys: hasKeys,
    blockedUntil: clearBlock ? null : blockedUntil ?? this.blockedUntil,
  );
}

/// The signed-in user's own profile and approval status, and this device.
class Account {
  final User user;
  final AccountStatus status;

  /// Why the account was rejected or suspended, when an admin gave a reason.
  final String? statusReason;

  final DeviceStatus device;

  const Account({
    required this.user,
    required this.status,
    this.statusReason,
    this.device = const DeviceStatus(),
  });

  bool get isApproved => status == AccountStatus.approved;

  /// Approved, linked and unlocked: chats, messages and profile changes
  /// work.
  bool get canUseApp =>
      isApproved &&
      device.role != DeviceRole.pending &&
      device.pinStatus.isUnlocked &&
      !device.isBlocked;

  /// Reads the API's `SelfUser` object. [fallbackStatus] is used when the
  /// user object has no `accountStatus` of its own.
  factory Account.fromJson(
    Map<String, dynamic> json, {
    Object? fallbackStatus,
    DeviceStatus? device,
  }) => Account(
    user: User.fromJson(json),
    status: AccountStatus.parse(json['accountStatus'] ?? fallbackStatus),
    statusReason: json['statusReason'] as String?,
    device: device ?? DeviceStatus(role: DeviceRole.parse(json['deviceRole'])),
  );

  /// Saved for offline starts. Only the role is kept of the device: the PIN
  /// status always comes from the server.
  Map<String, dynamic> toJson() => {
    ...user.toJson(),
    'accountStatus': status.name,
    'statusReason': statusReason,
    'deviceRole': device.role.name,
  };

  Account copyWith({User? user, DeviceStatus? device}) => Account(
    user: user ?? this.user,
    status: status,
    statusReason: statusReason,
    device: device ?? this.device,
  );
}

enum LinkStatus {
  /// Waiting for the primary to scan the QR code.
  pending,
  approved,
  rejected,
  expired;

  static LinkStatus parse(Object? value) => values.firstWhere(
    (status) => status.name == value,
    orElse: () => pending,
  );
}

/// A pending device's request to be linked by the account's primary.
class DeviceLink {
  final String linkId;

  /// The text to show as a QR code. Empty when read back with
  /// `GET /devices/link/{linkId}`.
  final String qrCode;
  final DateTime? expiresAt;
  final LinkStatus status;

  const DeviceLink({
    required this.linkId,
    this.qrCode = '',
    this.expiresAt,
    this.status = LinkStatus.pending,
  });

  factory DeviceLink.fromJson(Map<String, dynamic> json) => DeviceLink(
    linkId: json['linkId'] as String,
    qrCode: json['qrCode'] as String? ?? '',
    expiresAt: DateTime.tryParse(json['expiresAt'] as String? ?? '')?.toLocal(),
    status: LinkStatus.parse(json['status']),
  );
}

/// What sign-up adds on top of the verified phone number.
class SignUpDetails {
  final String name;

  /// The liveness selfie, uploaded as the profile photo once the account
  /// is approved.
  final Uint8List? photoBytes;

  const SignUpDetails({required this.name, this.photoBytes});
}

enum MessageStatus { sending, sent, delivered, read, failed }

/// What a message bubble shows.
enum MessageKind {
  /// Decrypted text (or a label for a type this app can't show yet).
  text,

  /// A server event, e.g. "Kasun added Nimal". Not encrypted.
  system,

  /// "This message was deleted".
  deleted,

  /// Can't be decrypted on this device, e.g. sent before it was linked
  /// and without a history copy.
  locked,
}

class Message {
  /// The message's UUID (`messageId`).
  final String id;
  final String text;
  final DateTime time;
  final bool isMe;
  final MessageStatus status;
  final MessageKind kind;

  /// The numeric position in the chat, for paging. `null` until sent.
  final int? cursor;
  final String? senderId;
  final String? senderName;

  const Message({
    required this.id,
    required this.text,
    required this.time,
    required this.isMe,
    this.status = MessageStatus.read,
    this.kind = MessageKind.text,
    this.cursor,
    this.senderId,
    this.senderName,
  });

  static const lockedText = "🔒 This message can't be shown on this device";

  Message copyWith({MessageStatus? status, int? cursor, DateTime? time}) =>
      Message(
        id: id,
        text: text,
        time: time ?? this.time,
        isMe: isMe,
        status: status ?? this.status,
        kind: kind,
        cursor: cursor ?? this.cursor,
        senderId: senderId,
        senderName: senderName,
      );
}

/// A 1:1 chat or a group, as the chat list shows it. Messages are loaded
/// separately, a page at a time.
class Chat {
  final String id;

  /// The other person in a 1:1 chat; for a group, the group's name and
  /// photo.
  final User user;
  final bool isGroup;
  final Message? lastMessage;
  final DateTime? lastActivity;
  final int unreadCount;
  final bool isPinned;
  final bool isTyping;

  const Chat({
    required this.id,
    required this.user,
    this.isGroup = false,
    this.lastMessage,
    this.lastActivity,
    this.unreadCount = 0,
    this.isPinned = false,
    this.isTyping = false,
  });

  /// For sorting: the newest message, else when the chat changed.
  DateTime get time =>
      lastMessage?.time ??
      lastActivity ??
      DateTime.fromMillisecondsSinceEpoch(0);

  Chat copyWith({
    Message? lastMessage,
    int? unreadCount,
    bool? isPinned,
    bool? isTyping,
  }) => Chat(
    id: id,
    user: user,
    isGroup: isGroup,
    lastMessage: lastMessage ?? this.lastMessage,
    lastActivity: lastActivity,
    unreadCount: unreadCount ?? this.unreadCount,
    isPinned: isPinned ?? this.isPinned,
    isTyping: isTyping ?? this.isTyping,
  );
}

/// One of the signed-in user's devices (`GET /devices`).
class DeviceInfo {
  final String deviceId;
  final int? signalDeviceId;
  final String platform;
  final String? name;
  final DeviceRole role;
  final bool isCurrent;
  final DateTime? lastActiveAt;
  final DateTime? linkedAt;

  const DeviceInfo({
    required this.deviceId,
    this.signalDeviceId,
    this.platform = 'other',
    this.name,
    this.role = DeviceRole.linked,
    this.isCurrent = false,
    this.lastActiveAt,
    this.linkedAt,
  });

  factory DeviceInfo.fromJson(Map<String, dynamic> json) => DeviceInfo(
    deviceId: json['deviceId'] as String,
    signalDeviceId: (json['signalDeviceId'] as num?)?.toInt(),
    platform: json['platform'] as String? ?? 'other',
    name: json['deviceName'] as String?,
    role: DeviceRole.parse(json['role']),
    isCurrent: json['isCurrent'] == true,
    lastActiveAt: _time(json['lastActiveAt']),
    linkedAt: _time(json['linkedAt']),
  );

  /// The device's name, or its platform.
  String get label {
    final named = name?.trim() ?? '';
    if (named.isNotEmpty) return named;
    return switch (platform) {
      'android' => 'Android phone',
      'ios' => 'iPhone',
      'web' => 'Web browser',
      _ => 'Device',
    };
  }
}

/// A link request as the primary sees it after scanning the QR code.
class LinkRequest {
  final String linkId;
  final LinkStatus status;

  /// The device's link key as the server has it (base64). Must equal the
  /// QR code's key.
  final String publicKey;
  final DeviceInfo device;
  final DateTime? expiresAt;

  const LinkRequest({
    required this.linkId,
    required this.status,
    required this.publicKey,
    required this.device,
    this.expiresAt,
  });

  factory LinkRequest.fromJson(Map<String, dynamic> json) => LinkRequest(
    linkId: json['linkId'] as String,
    status: LinkStatus.parse(json['status']),
    publicKey: json['publicKey'] as String? ?? '',
    device: DeviceInfo.fromJson({
      'deviceId': '',
      ...?(json['device'] as Map?)?.cast<String, dynamic>(),
    }),
    expiresAt: _time(json['expiresAt']),
  );
}

/// A ChatWBee user found in the address book.
class ContactMatch {
  final User user;

  /// The contact's name in the address book.
  final String? localName;

  const ContactMatch(this.user, {this.localName});

  String get displayName => localName ?? user.name;
}

DateTime? _time(Object? value) =>
    DateTime.tryParse(value as String? ?? '')?.toLocal();
