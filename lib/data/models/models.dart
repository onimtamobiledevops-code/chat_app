import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';

import '../../core/utils/data_image.dart';
import '../../core/utils/links.dart';
import '../../core/utils/text_format.dart';
import 'call_key.dart';

/// What someone is online on (MOBILE_INTEGRATION §6 "Presence").
enum OnlineOn {
  mobile,
  web;

  /// The server's `onlineOn` list; anything this app doesn't know is left
  /// out.
  static List<OnlineOn> parse(Object? value) => [
    if (value is List)
      for (final device in values)
        if (value.contains(device.name)) device,
  ];
}

/// The app's own logo, also the picture of the ChatWBee chat.
const chatWBeeLogo = 'asset/chat6.jpeg';

/// A picture's address from the API. `null` or `""` means none: e.g. for
/// someone who blocked the user, whose picture the server leaves out
/// (MOBILE_INTEGRATION §6 "Blocking").
String? pictureUrl(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

class User {
  /// For ChatWBee users this is the phone number in E.164 format,
  /// e.g. `+94771234567`.
  final String id;
  final String name;
  final bool isOnline;

  /// While [isOnline]: their phone, a computer or both. Empty if the
  /// server doesn't say.
  final List<OnlineOn> onlineOn;

  /// When they were last online, if the server says.
  final DateTime? lastSeen;
  final String? about;
  final String? photoUrl;
  final Uint8List? photoBytes;

  /// A picture that comes with the app, e.g. [chatWBeeLogo].
  final String? photoAsset;

  const User({
    required this.id,
    required this.name,
    this.isOnline = false,
    this.onlineOn = const [],
    this.lastSeen,
    this.about,
    this.photoUrl,
    this.photoBytes,
    this.photoAsset,
  });

  /// Reads a ChatWBee user object. Users without a name show their number.
  factory User.fromJson(Map<String, dynamic> json) {
    final id = (json['userId'] ?? json['id'] ?? json['phoneNumber']) as String;
    final name = (json['name'] as String?)?.trim() ?? '';
    return User(
      id: id,
      name: name.isEmpty ? id : name,
      isOnline: json['isOnline'] == true,
      onlineOn: OnlineOn.parse(json['onlineOn']),
      lastSeen: json['lastSeen'] is String
          ? DateTime.tryParse(json['lastSeen'] as String)?.toLocal()
          : null,
      about: json['about'] as String?,
      photoUrl: pictureUrl(json['profileImageUrl']),
    );
  }

  Map<String, dynamic> toJson() => {
    'userId': id,
    'name': name,
    'isOnline': isOnline,
    'lastSeen': lastSeen?.toUtc().toIso8601String(),
    'about': about,
    'profileImageUrl': photoUrl,
  };

  User copyWith({
    String? name,
    String? about,
    String? photoUrl,
    bool? isOnline,
    DateTime? lastSeen,
  }) => User(
    id: id,
    name: name ?? this.name,
    isOnline: isOnline ?? this.isOnline,
    onlineOn: onlineOn,
    lastSeen: lastSeen ?? this.lastSeen,
    about: about ?? this.about,
    photoUrl: photoUrl ?? this.photoUrl,
    photoBytes: photoBytes,
    photoAsset: photoAsset,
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

/// The community an admin approved the account into (`user.location` in
/// the API), shown as the app's branding: its name and logo.
class Community {
  final int? id;
  final String name;

  /// What to call it, e.g. "Colombo Club".
  final String displayName;
  final String? logoUrl;

  const Community({
    this.id,
    required this.name,
    required this.displayName,
    this.logoUrl,
  });

  /// `null` until the account is approved into a community.
  static Community? tryParse(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final name = (json['name'] as String?)?.trim() ?? '';
    final displayName = (json['displayName'] as String?)?.trim() ?? '';
    if (name.isEmpty && displayName.isEmpty) return null;
    final logo = (json['logoUrl'] as String?)?.trim() ?? '';
    return Community(
      id: (json['id'] as num?)?.toInt(),
      name: name.isEmpty ? displayName : name,
      displayName: displayName.isEmpty ? name : displayName,
      logoUrl: logo.isEmpty ? null : logo,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'displayName': displayName,
    'logoUrl': logoUrl,
  };
}

/// The signed-in user's own profile and approval status, and this device.
class Account {
  final User user;
  final AccountStatus status;

  /// Why the account was rejected or suspended, when an admin gave a reason.
  final String? statusReason;

  final DeviceStatus device;

  /// Its community's name and logo; `null` until approved into one.
  final Community? community;

  const Account({
    required this.user,
    required this.status,
    this.statusReason,
    this.device = const DeviceStatus(),
    this.community,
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
  /// user object has no `accountStatus` of its own, and [fallbackCommunity]
  /// when it says nothing about its `location`.
  factory Account.fromJson(
    Map<String, dynamic> json, {
    Object? fallbackStatus,
    DeviceStatus? device,
    Community? fallbackCommunity,
  }) => Account(
    user: User.fromJson(json),
    status: AccountStatus.parse(json['accountStatus'] ?? fallbackStatus),
    statusReason: json['statusReason'] as String?,
    device: device ?? DeviceStatus(role: DeviceRole.parse(json['deviceRole'])),
    community: json.containsKey('location')
        ? Community.tryParse(json['location'])
        : fallbackCommunity,
  );

  /// Saved for offline starts. Only the role is kept of the device: the PIN
  /// status always comes from the server.
  Map<String, dynamic> toJson() => {
    ...user.toJson(),
    'accountStatus': status.name,
    'statusReason': statusReason,
    'deviceRole': device.role.name,
    'location': community?.toJson(),
  };

  Account copyWith({User? user, DeviceStatus? device}) => Account(
    user: user ?? this.user,
    status: status,
    statusReason: statusReason,
    device: device ?? this.device,
    community: community,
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
  /// Decrypted text and/or an attachment (or a label for a type this app
  /// can't show yet).
  text,

  /// From the server, e.g. "Kasun added Nimal", a call's line or a message
  /// from the ChatWBee team: see [Message.systemEvent]. Not encrypted.
  system,

  /// "This message was deleted".
  deleted,

  /// Can't be decrypted on this device, e.g. sent before it was linked
  /// and without a history copy.
  locked,

  /// A call's media key, for the app itself: see [Message.callKey]. The
  /// chat doesn't show it.
  callKey,

  /// View once, without its content: see [Message.viewOnce]. The content
  /// is only fetched to be shown, and never kept.
  viewOnce,
}

/// A message each recipient can open a single time (MOBILE_INTEGRATION §8
/// "View once"): a text, photo, video or voice message. The server sends
/// it without its content, which this phone never keeps.
class ViewOnce {
  /// What it is; `null` for a text.
  final AttachmentKind? kind;

  /// On the user's own message: someone has opened it. On another's: the
  /// user has.
  final bool opened;

  /// The sender's `senderSignalDeviceId`, to decrypt it once opened: the
  /// answer to opening it doesn't say.
  final int? senderDevice;

  const ViewOnce({this.kind, this.opened = false, this.senderDevice});

  /// From the API's message `type`.
  factory ViewOnce.ofType(
    Object? type, {
    bool opened = false,
    int? senderDevice,
  }) => ViewOnce(
    kind: switch (type) {
      'image' => AttachmentKind.image,
      'video' => AttachmentKind.video,
      'voice' => AttachmentKind.voice,
      'audio' => AttachmentKind.audio,
      _ => null,
    },
    opened: opened,
    senderDevice: senderDevice,
  );

  /// The kinds that can be sent view once.
  static bool allows(AttachmentKind? kind) => kind != AttachmentKind.file;

  /// "Photo", "Video", "Voice message", "Audio" or "Message".
  String get label => kind?.label ?? 'Message';

  /// For notifications and reply quotes, e.g. "📷 View once photo".
  String get preview {
    final what = 'View once ${label.toLowerCase()}';
    return kind == null ? what : '${kind!.emoji} $what';
  }

  ViewOnce withOpened(bool opened) =>
      ViewOnce(kind: kind, opened: opened, senderDevice: senderDevice);

  @override
  bool operator ==(Object other) =>
      other is ViewOnce &&
      other.kind == kind &&
      other.opened == opened &&
      other.senderDevice == senderDevice;

  @override
  int get hashCode => Object.hash(kind, opened, senderDevice);
}

/// Someone's emoji on a message. Reactions are not end-to-end encrypted.
class Reaction {
  final String userId;
  final String emoji;

  const Reaction(this.userId, this.emoji);
}

/// A reaction newer than its chat's last message: the chat list shows it
/// instead, e.g. "Nimal reacted 👍 to …" (MOBILE_INTEGRATION §7).
class LastReaction {
  final String userId;
  final String? userName;
  final String emoji;

  /// What they reacted to, decrypted like the last message.
  final Message? message;

  const LastReaction({
    required this.userId,
    required this.emoji,
    this.userName,
    this.message,
  });
}

/// A web page's preview in a message, as on WhatsApp, for the first link in
/// its text. The sender's phone makes it and sends it inside the encrypted
/// payload (`preview`); whoever receives it asks no one
/// (MOBILE_INTEGRATION §6 "Link previews").
class MessageLink {
  /// The most a received picture or icon may be, as a `data:` address.
  static const maxDataUri = 100000;

  /// Up to this many devices in the chat, the sharp picture goes; with
  /// more, the small one, as each device gets its own copy.
  static const maxDevicesForSharp = 40;

  /// The link in the text.
  final String url;
  final String? title;
  final String? description;

  /// The website's own name, e.g. "Ballys".
  final String? siteName;

  /// The page's picture, as sent: sharp (600 px wide), or small for a
  /// chat with many devices.
  final Uint8List? image;

  /// The same picture small (32 KB as text), kept on the sender's phone
  /// for a chat with more than [maxDevicesForSharp] devices. Never sent
  /// beside [image].
  final Uint8List? smallImage;

  /// The website's small icon.
  final Uint8List? icon;

  MessageLink({
    required this.url,
    this.title,
    this.description,
    this.siteName,
    this.image,
    this.smallImage,
    this.icon,
  });

  /// The preview in a message's [payload], or `null` if it has none, or
  /// nothing to show, or no link in its text.
  ///
  /// Where it goes is read from the text: the preview's own `url` is only
  /// what the sender's app claims. Only pictures inside the message are
  /// shown, and none longer than [maxDataUri] characters.
  static MessageLink? fromPayload(Map<String, dynamic>? payload) {
    final text = payload?['text'];
    final preview = payload?['preview'];
    // What this app sent before the guide had previews (until 2026-12-16):
    // the picture without its `data:` address.
    final old = payload?['link'];
    final json = preview is Map
        ? preview
        : old is Map
        ? old
        : null;
    if (json == null || text is! String) return null;
    final uri = findLinks(text).firstOrNull?.uri;
    if (uri == null) return null;
    String? line(Object? value) =>
        value is String && value.trim().isNotEmpty ? value.trim() : null;
    final thumbnail = json['thumbnail'];
    final link = MessageLink(
      url: '$uri',
      title: line(json['title']),
      description: line(json['description']),
      siteName: line(json['siteName']),
      image: identical(json, old) && thumbnail is String
          ? decodeBase64(thumbnail)
          : dataImage(thumbnail, maxLength: maxDataUri),
      icon: dataImage(json['icon'], maxLength: maxDataUri),
    );
    return link.title == null && link.image == null ? null : link;
  }

  /// [payload] with [link] as its preview, or with none.
  static Map<String, dynamic> inPayload(
    Map<String, dynamic> payload,
    MessageLink? link,
  ) => {...payload, 'preview': ?link?.toJson()}
    ..removeWhere(
      (key, _) => key == 'link' || (key == 'preview' && link == null),
    );

  Map<String, dynamic> toJson() => {
    'url': url,
    'title': ?title,
    'description': ?description,
    'siteName': ?siteName,
    if (image case final image?) 'thumbnail': jpegDataUri(image),
    if (icon case final icon?) 'icon': pictureDataUri(icon),
  };

  /// About how many characters the pictures add to a message.
  int get pictureLength =>
      (image == null ? 0 : dataUriLength(image!.length)) +
      (icon == null ? 0 : dataUriLength(icon!.length));

  Uri get uri => Uri.parse(url);

  /// Whether this is still the first link in [text]: an edit that changes
  /// that drops the preview.
  bool isFirstIn(String text) => '${findLinks(text).firstOrNull?.uri}' == url;

  late final ({int width, int height})? imageSize = image == null
      ? null
      : pictureSize(image!);

  /// As it fits in a message with [textBytes] of text and at most
  /// [maxBytes] in all: with the sharp picture, else the small one, else
  /// none, else not even the icon.
  MessageLink fitting(int textBytes, int maxBytes) {
    bool fits(MessageLink link) => textBytes + link.pictureLength <= maxBytes;
    if (fits(this)) return this;
    final small = withSmallImage();
    if (small.image != null && fits(small)) return small;
    final bare = withoutImage();
    return fits(bare)
        ? bare
        : MessageLink(
            url: url,
            title: title,
            description: description,
            siteName: siteName,
          );
  }

  /// As it goes to a chat of [devices] devices: with more than
  /// [maxDevicesForSharp], the small picture (MOBILE_INTEGRATION §6).
  MessageLink forDevices(int devices) =>
      devices <= maxDevicesForSharp || smallImage == null
      ? this
      : withSmallImage();

  /// With the small picture in place of the sharp one, e.g. for a chat of
  /// many devices, or when the message would be too big.
  MessageLink withSmallImage() => MessageLink(
    url: url,
    title: title,
    description: description,
    siteName: siteName,
    image: smallImage,
    icon: icon,
  );

  /// Without the picture, e.g. when the message would be too big with it.
  MessageLink withoutImage() => MessageLink(
    url: url,
    title: title,
    description: description,
    siteName: siteName,
    icon: icon,
  );
}

/// The message a reply quotes. The server only stores its id; the quoted
/// text travels inside the encrypted payload (MOBILE_INTEGRATION §8).
/// ChatWBee Web leaves it out: then [isBare], and the app looks it up.
class ReplyTo {
  final String messageId;
  final String? senderId;
  final String preview;

  const ReplyTo({required this.messageId, this.senderId, this.preview = ''});

  ReplyTo.of(Message message)
    : messageId = message.id,
      senderId = message.senderId,
      preview = message.preview;

  /// Deleted for this user, or sent before they joined.
  const ReplyTo.gone(this.messageId)
    : senderId = null,
      preview = "This message isn't available";

  bool get isBare => preview.isEmpty;
}

/// The status a message answers. Like the rest of the message, only inside
/// the encrypted payload (`statusReply`), so it still shows once the status
/// has expired (MOBILE_INTEGRATION, "Replying to a status").
class StatusReply {
  static const maxText = 200;

  /// The thumbnail's address, in characters.
  static const maxThumbnail = 100000;

  /// The longest side of a thumbnail this app makes.
  static const thumbnailSide = 120;

  final String statusId;

  /// Who posted the status.
  final String ownerId;
  final bool isPhoto;

  /// Its words, or a photo's caption. May be empty.
  final String text;

  /// A photo, small.
  final Uint8List? thumbnail;

  StatusReply({
    required this.statusId,
    required this.ownerId,
    this.isPhoto = false,
    String? text,
    this.thumbnail,
  }) : text = _cut(text?.trim() ?? '');

  /// `null` if the message's [payload] has none.
  static StatusReply? fromPayload(Map<String, dynamic>? payload) {
    final json = payload?['statusReply'];
    if (json is! Map) return null;
    final ownerId = json['ownerId'];
    if (ownerId is! String || ownerId.isEmpty) return null;
    final statusId = json['statusId'], text = json['text'];
    final isPhoto = json['type'] == 'image';
    return StatusReply(
      statusId: statusId is String ? statusId : '',
      ownerId: ownerId,
      isPhoto: isPhoto,
      text: text is String ? text : null,
      thumbnail: isPhoto ? _small(json['thumbnail']) : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'statusId': statusId,
    'ownerId': ownerId,
    'type': isPhoto ? 'image' : 'text',
    if (text.isNotEmpty) 'text': text,
    if (thumbnail case final thumbnail?) 'thumbnail': jpegDataUri(thumbnail),
  };

  /// What the quote says under whose status it is.
  String get preview => !isPhoto
      ? plainText(text)
      : '${AttachmentKind.image.emoji} '
            '${text.isEmpty ? AttachmentKind.image.label : plainText(text)}';

  /// Only a picture sent inside the message, and no bigger than a
  /// thumbnail is: a few bytes can claim to be enormous.
  static Uint8List? _small(Object? uri) {
    if (uri is! String || uri.length > maxThumbnail) return null;
    final picture = dataImage(uri);
    final size = picture == null ? null : pictureSize(picture);
    return size != null && size.width <= 1000 && size.height <= 1000
        ? picture
        : null;
  }

  /// At most [maxText] long, not halfway through an emoji.
  static String _cut(String text) {
    if (text.length <= maxText) return text;
    final half = (text.codeUnitAt(maxText - 1) & 0xFC00) == 0xD800;
    return text.substring(0, half ? maxText - 1 : maxText);
  }
}

/// The kinds the upload endpoints and message `type` know.
enum AttachmentKind {
  image('📷', 'Photo'),
  video('🎥', 'Video'),
  audio('🎵', 'Audio'),
  voice('🎤', 'Voice message'),
  file('📄', 'File');

  const AttachmentKind(this.emoji, this.label);

  final String emoji;
  final String label;

  static AttachmentKind parse(Object? value) =>
      values.firstWhere((kind) => kind.name == value, orElse: () => file);
}

/// A file in a message (MOBILE_INTEGRATION §9). The server knows its id,
/// URL, size and kind; the [key], [digest], name and type only travel
/// inside the encrypted message.
class MessageAttachment {
  final AttachmentKind kind;

  /// `attachmentId`; `null` until uploaded.
  final String? id;

  /// Where the encrypted file can be downloaded.
  final String? url;
  final int? size;
  final int? durationSeconds;

  /// Base64: 64 bytes, the AES key then the HMAC key.
  final String? key;

  /// Base64 SHA-256 of the encrypted file.
  final String? digest;
  final String? fileName;
  final String? mime;
  final int? width;
  final int? height;

  /// Base64 JPEG, small, so its bubble shows a picture before the file is
  /// downloaded: a video's first frame, or the top of a PDF's first page.
  final String? thumbnail;

  /// PDFs: how many pages.
  final int? pages;

  /// Voice notes: how loud each part is, 0–100, to draw the waveform.
  final List<int>? waveform;

  /// The file on this device: being sent, or already downloaded.
  final String? localPath;

  const MessageAttachment({
    required this.kind,
    this.id,
    this.url,
    this.size,
    this.durationSeconds,
    this.key,
    this.digest,
    this.fileName,
    this.mime,
    this.width,
    this.height,
    this.thumbnail,
    this.pages,
    this.waveform,
    this.localPath,
  });

  /// Reads the `attachment` of a decrypted payload, with the server's
  /// [server] entry for the same file.
  factory MessageAttachment.fromPayload(
    Map<String, dynamic> json, {
    Map<String, dynamic>? server,
  }) => MessageAttachment(
    kind: AttachmentKind.parse(json['kind'] ?? server?['kind']),
    id: (server?['attachmentId'] ?? server?['id'] ?? json['id']) as String?,
    url: server?['url'] as String?,
    size: _int(json['size']) ?? _int(server?['size']),
    durationSeconds:
        _int(server?['durationSeconds']) ?? _int(json['durationSeconds']),
    key: json['key'] as String?,
    digest: json['digest'] as String?,
    fileName: json['fileName'] as String?,
    mime: json['mime'] as String?,
    width: _int(json['width']),
    height: _int(json['height']),
    thumbnail: json['thumbnail'] as String?,
    pages: _int(json['pages']),
    waveform: _waveform(json['waveform']),
  );

  /// Base64 of one byte per bar, as [toPayload] writes it.
  static List<int>? _waveform(Object? value) {
    try {
      final bytes = switch (value) {
        String() => base64Decode(value),
        List() => [for (final level in value) (level as num).toInt()],
        _ => null,
      };
      if (bytes == null || bytes.isEmpty) return null;
      return [for (final level in bytes.take(128)) level.clamp(0, 100)];
    } on Object {
      return null;
    }
  }

  /// An attachment only the server describes: it can't be opened here.
  factory MessageAttachment.fromServer(Map<String, dynamic> json) =>
      MessageAttachment(
        kind: AttachmentKind.parse(json['kind']),
        id: (json['attachmentId'] ?? json['id']) as String?,
        url: json['url'] as String?,
        size: _int(json['size']),
        durationSeconds: _int(json['durationSeconds']),
      );

  /// What goes inside the encrypted payload.
  Map<String, dynamic> toPayload() => {
    'id': ?id,
    'kind': kind.name,
    'key': ?key,
    'digest': ?digest,
    'fileName': ?fileName,
    'mime': ?mime,
    'size': ?size,
    'width': ?width,
    'height': ?height,
    'durationSeconds': ?durationSeconds,
    'thumbnail': ?thumbnail,
    'pages': ?pages,
    'waveform': ?(waveform == null
        ? null
        : base64Encode([for (final level in waveform!) level.clamp(0, 100)])),
  };

  /// Has what's needed to download and decrypt it, or is on this device.
  bool get canOpen =>
      localPath != null || (url != null && key != null && digest != null);

  /// For bubbles: 1.0 when the size isn't known.
  double get aspectRatio {
    final w = width, h = height;
    if (w == null || h == null || w <= 0 || h <= 0) return 1;
    return (w / h).clamp(0.5, 2.0);
  }

  MessageAttachment copyWith({
    String? id,
    String? url,
    int? size,
    String? key,
    String? digest,
    String? localPath,
  }) => MessageAttachment(
    kind: kind,
    id: id ?? this.id,
    url: url ?? this.url,
    size: size ?? this.size,
    durationSeconds: durationSeconds,
    key: key ?? this.key,
    digest: digest ?? this.digest,
    fileName: fileName,
    mime: mime,
    width: width,
    height: height,
    thumbnail: thumbnail,
    pages: pages,
    waveform: waveform,
    localPath: localPath ?? this.localPath,
  );
}

/// Someone named with "@" in a group message. [name] is exactly what the
/// text says after the "@", so the bubble can highlight it.
class Mention {
  final String userId;
  final String name;

  const Mention(this.userId, this.name);

  Map<String, dynamic> toJson() => {'userId': userId, 'name': name};

  /// From a decrypted payload's `mentions` ([named]) and the server's
  /// list of numbers ([served]), which may name people the payload
  /// doesn't (another app).
  static List<Mention> parse(Object? named, Object? served) {
    final mentions = <String, Mention>{};
    for (final entry in named is List ? named : const []) {
      if (entry is Map && entry['userId'] is String) {
        final id = entry['userId'] as String;
        mentions[id] = Mention(id, entry['name'] as String? ?? '');
      }
    }
    for (final id in served is List ? served : const []) {
      if (id is String) mentions.putIfAbsent(id, () => Mention(id, ''));
    }
    return mentions.values.toList();
  }

  /// The ones of [picked] still in [text], once each: a name picked and
  /// then deleted isn't a mention.
  static List<Mention> stillIn(String text, Iterable<Mention> picked) {
    final kept = <String, Mention>{};
    for (final mention in picked) {
      if (mention.name.isNotEmpty && text.contains('@${mention.name}')) {
        kept.putIfAbsent(mention.userId, () => mention);
      }
    }
    return kept.values.toList();
  }

  @override
  bool operator ==(Object other) =>
      other is Mention && other.userId == userId && other.name == name;

  @override
  int get hashCode => Object.hash(userId, name);
}

class Message {
  /// The longest text a message can have, in UTF-8 bytes. The server takes
  /// envelopes up to 256 KB (MOBILE_INTEGRATION §14); encryption and base64
  /// make the text about a third bigger.
  static const maxTextBytes = 160000;

  /// Whether [text] is short enough to send.
  static bool fits(String text) => utf8.encode(text).length <= maxTextBytes;

  /// The message's UUID (`messageId`).
  final String id;

  /// The text, or an attachment's caption (may be empty).
  final String text;
  final DateTime time;
  final bool isMe;
  final MessageStatus status;
  final MessageKind kind;

  /// The numeric position in the chat, for paging. `null` until sent.
  final int? cursor;
  final String? senderId;
  final String? senderName;
  final MessageAttachment? attachment;
  final ReplyTo? replyTo;

  /// The status it answers, if any.
  final StatusReply? statusReply;
  final bool isEdited;
  final bool isForwarded;
  final List<Reaction> reactions;

  /// Group members named with "@".
  final List<Mention> mentions;

  /// Shared by photos and videos picked and sent together, one message
  /// each; the chat shows two or more in a row as one album, as on
  /// WhatsApp.
  final String? albumId;

  /// The preview of a web link in the text, if the sender's phone made one.
  final MessageLink? link;

  /// What a system message is about, if the server says, e.g. `call_missed`
  /// or `announcement` (MOBILE_INTEGRATION §8).
  final String? systemEvent;

  /// The key of a call in this chat, which came as a message.
  final CallKey? callKey;

  /// Sent view once: shown as a card, never with its content. While the
  /// user's own is being sent it still has its content (to try again);
  /// once sent, it's [MessageKind.viewOnce] like any other.
  final ViewOnce? viewOnce;

  /// Sent while the chat's disappearing messages were on: it goes for
  /// everyone at this time (MOBILE_INTEGRATION §7 "Disappearing
  /// messages"). `null` stays.
  final DateTime? expiresAt;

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
    this.attachment,
    this.replyTo,
    this.statusReply,
    this.isEdited = false,
    this.isForwarded = false,
    this.reactions = const [],
    this.mentions = const [],
    this.albumId,
    this.link,
    this.systemEvent,
    this.callKey,
    this.viewOnce,
    this.expiresAt,
  });

  /// Its disappearing time has come: shown no more, and forgotten.
  bool get hasExpired {
    final at = expiresAt;
    return at != null && !at.isAfter(clock.now());
  }

  /// Whether [userId] is named with "@".
  bool mentionsUser(String? userId) =>
      userId != null && mentions.any((m) => m.userId == userId);

  static const lockedText = "🔒 This message can't be shown on this device";
  static const deletedText = '⊘ This message was deleted';

  /// The API's message `type`.
  String get type => attachment?.kind.name ?? viewOnce?.kind?.name ?? 'text';

  /// Decrypted, sent and not deleted: can be replied to, forwarded, etc.
  /// Not view once: that can't be copied, forwarded, saved or edited.
  bool get isReadable => kind == MessageKind.text && viewOnce == null;

  /// Ticks are for the user's own messages, but not deleted ones
  /// (MOBILE_INTEGRATION §8 "Delivery and read ticks").
  bool get hasTicks =>
      isMe &&
      (kind == MessageKind.text ||
          kind == MessageKind.locked ||
          kind == MessageKind.viewOnce);

  /// View once and not deleted: shown as its card.
  bool get isViewOnce =>
      viewOnce != null &&
      (kind == MessageKind.text || kind == MessageKind.viewOnce);

  /// The user's own view once message once it's sent: without its
  /// content, which this phone doesn't keep.
  Message sealed() => Message(
    id: id,
    text: viewOnce?.preview ?? text,
    time: time,
    isMe: isMe,
    status: status,
    kind: MessageKind.viewOnce,
    cursor: cursor,
    senderId: senderId,
    senderName: senderName,
    isForwarded: isForwarded,
    reactions: reactions,
    viewOnce: viewOnce ?? const ViewOnce(),
    expiresAt: expiresAt,
  );

  /// The server has it, but it hasn't reached anyone's device yet.
  bool get isUndelivered => hasTicks && status == MessageStatus.sent;

  /// With the ticks [status] means, unless it got further already: an
  /// answer from before can come after a newer one.
  Message reached(MessageStatus status) {
    final isOlder =
        const {
          MessageStatus.delivered,
          MessageStatus.read,
        }.contains(this.status) &&
        status.index < this.status.index;
    return isOlder || status == this.status ? this : copyWith(status: status);
  }

  /// A call's line, e.g. "📞 Missed voice call": shown with its time.
  bool get isCallLine =>
      kind == MessageKind.system && (systemEvent?.startsWith('call_') ?? false);

  /// An admin's message to a group, sent as ChatWBee: shown as a card.
  bool get isAnnouncement =>
      kind == MessageKind.system && systemEvent == 'announcement';

  /// Written by the ChatWBee team: an announcement, or a message in the
  /// ChatWBee chat. People read it like any message, though it's a system
  /// message, and admins can change or delete it at any time.
  bool get isFromTeam =>
      kind == MessageKind.system &&
      const {'announcement', 'welcome', 'admin_message'}.contains(systemEvent);

  /// The text as the chat shows it: an announcement's card has an icon of
  /// its own in place of the "📢 ".
  String get shownText => isAnnouncement && text.startsWith(_megaphone)
      ? text.substring(_megaphone.length).trimLeft()
      : text;

  static const _megaphone = '📢';

  /// Someone wrote the text, so its formatting shows, unlike in an event's
  /// line such as "Kasun added Nimal".
  bool get isWritten => isReadable || isFromTeam;

  /// For reply quotes and notifications, e.g. "📷 Photo" or "📷 Look!".
  String get preview => isWritten ? plainText(markedPreview) : markedPreview;

  /// [preview] as typed, with its formatting's markers, for the chat list.
  String get markedPreview {
    if (isViewOnce) return viewOnce!.preview;
    if (kind == MessageKind.callKey) return CallKey.preview;
    final attachment = this.attachment;
    if (attachment == null || kind != MessageKind.text) return text;
    return '${attachment.kind.emoji} '
        '${text.isEmpty ? attachment.kind.label : text}';
  }

  Message copyWith({
    String? text,
    MessageStatus? status,
    MessageKind? kind,
    int? cursor,
    DateTime? time,
    MessageAttachment? attachment,
    ReplyTo? replyTo,
    bool? isEdited,
    List<Reaction>? reactions,
    List<Mention>? mentions,
    MessageLink? link,
    bool dropLink = false,
    ViewOnce? viewOnce,
    DateTime? expiresAt,
    bool dropExpiry = false,
  }) => Message(
    id: id,
    text: text ?? this.text,
    time: time ?? this.time,
    isMe: isMe,
    status: status ?? this.status,
    kind: kind ?? this.kind,
    cursor: cursor ?? this.cursor,
    senderId: senderId,
    senderName: senderName,
    attachment: attachment ?? this.attachment,
    replyTo: replyTo ?? this.replyTo,
    statusReply: statusReply,
    isEdited: isEdited ?? this.isEdited,
    isForwarded: isForwarded,
    reactions: reactions ?? this.reactions,
    mentions: mentions ?? this.mentions,
    albumId: albumId,
    link: dropLink ? null : link ?? this.link,
    systemEvent: systemEvent,
    callKey: callKey,
    viewOnce: viewOnce ?? this.viewOnce,
    expiresAt: dropExpiry ? null : expiresAt ?? this.expiresAt,
  );
}

/// Someone who has read a message (`GET …/seen`).
class ReadReceipt {
  final String userId;
  final String name;
  final DateTime? readAt;

  const ReadReceipt({required this.userId, required this.name, this.readAt});

  factory ReadReceipt.fromJson(Map<String, dynamic> json) {
    final userId = json['userId'] as String;
    final name = (json['name'] as String?)?.trim() ?? '';
    return ReadReceipt(
      userId: userId,
      name: name.isEmpty ? userId : name,
      readAt: _time(json['readAt']),
    );
  }
}

enum GroupRole {
  admin,
  member;

  static GroupRole parse(Object? value) => value == 'admin' ? admin : member;
}

/// A person in a chat, with their role in a group.
class ChatMember {
  final User user;
  final GroupRole role;

  const ChatMember(this.user, {this.role = GroupRole.member});

  factory ChatMember.fromJson(Map<String, dynamic> json) =>
      ChatMember(User.fromJson(json), role: GroupRole.parse(json['role']));

  bool get isAdmin => role == GroupRole.admin;
}

/// How long to mute a chat for (`POST /chats/{chatId}/mute`).
enum MuteFor {
  eightHours('8h', '8 hours', Duration(hours: 8)),
  week('1w', '1 week', Duration(days: 7)),
  year('1y', '1 year', Duration(days: 365)),
  always('always', 'Always', null);

  const MuteFor(this.id, this.label, this.duration);

  /// As the API takes it.
  final String id;
  final String label;
  final Duration? duration;

  /// When a mute from [now] ends; `null` for [always].
  DateTime? endsAfter(DateTime now) {
    final duration = this.duration;
    return duration == null ? null : now.add(duration);
  }
}

/// How long a chat's new messages last before they go for everyone
/// (`POST /chats/{chatId}/disappearing`, MOBILE_INTEGRATION §7
/// "Disappearing messages").
enum Disappearing {
  off('off', 'Off', Duration.zero),
  day('24h', '24 hours', Duration(hours: 24)),
  week('7d', '7 days', Duration(days: 7)),
  ninetyDays('90d', '90 days', Duration(days: 90));

  const Disappearing(this.id, this.label, this.duration);

  /// As the API takes it.
  final String id;
  final String label;
  final Duration duration;

  bool get isOn => this != off;

  /// A chat's `disappearingSeconds`. A time the app doesn't offer is
  /// still on, shown as the nearest it does.
  static Disappearing ofSeconds(int seconds) {
    if (seconds <= 0) return off;
    return values
        .where((timer) => timer.isOn)
        .reduce(
          (best, timer) =>
              (timer.duration.inSeconds - seconds).abs() <
                  (best.duration.inSeconds - seconds).abs()
              ? timer
              : best,
        );
  }
}

/// The user's starred and pinned messages in one chat, by id, the oldest
/// mark first (MOBILE_INTEGRATION §7 "Starred and pinned messages"). Kept on
/// the server for each user: nobody else sees them, and they're the same on
/// all the user's devices.
class MessageMarks {
  final List<String> starred;
  final List<String> pinned;

  const MessageMarks({this.starred = const [], this.pinned = const []});

  factory MessageMarks.fromJson(Map<String, dynamic> json) {
    List<String> ids(Object? list) => [
      if (list is List)
        for (final id in list)
          if (id is String) id,
    ];
    return MessageMarks(
      starred: ids(json['starred']),
      pinned: ids(json['pinned']),
    );
  }

  bool isStarred(String messageId) => starred.contains(messageId);

  bool isPinned(String messageId) => pinned.contains(messageId);

  /// Starred now, the newest mark; or not.
  MessageMarks withStar(String messageId, bool on) =>
      MessageMarks(starred: _with(starred, messageId, on), pinned: pinned);

  /// Pinned now, the newest mark; or not.
  MessageMarks withPin(String messageId, bool on) =>
      MessageMarks(starred: starred, pinned: _with(pinned, messageId, on));

  /// Without [messageId], e.g. deleted.
  MessageMarks without(String messageId) =>
      withStar(messageId, false).withPin(messageId, false);

  /// Marked already, it keeps its place.
  static List<String> _with(List<String> ids, String id, bool on) =>
      on && ids.contains(id)
      ? ids
      : [
          for (final other in ids)
            if (other != id) other,
          if (on) id,
        ];
}

/// A starred message somewhere among the user's chats (`GET /marks`).
typedef StarredMessage = ({String chatId, String messageId});

/// A 1:1 chat or a group, as the chat list shows it. Messages are loaded
/// separately, a page at a time.
class Chat {
  final String id;

  /// The other person in a 1:1 chat; for a group, the group's name and
  /// photo.
  final User user;
  final bool isGroup;
  final Message? lastMessage;

  /// Set while someone's reaction is newer than [lastMessage].
  final LastReaction? lastReaction;
  final DateTime? lastActivity;
  final int unreadCount;
  final bool isPinned;

  /// One of the user's favourites, kept on the server so all their
  /// devices show the same ones (MOBILE_INTEGRATION §7 "Favourites"). Not
  /// pinning: it doesn't move the chat.
  final bool isFavourite;
  final bool isTyping;

  /// Everyone in the chat, the signed-in user too.
  final List<ChatMember> members;

  /// Groups: the signed-in user's role.
  final GroupRole role;

  /// Groups: only admins can send messages.
  final bool adminOnlyMessaging;

  /// Muted by the user, on all their devices (MOBILE_INTEGRATION §7
  /// "Muting a chat"): see [isMuted].
  final bool muted;

  /// When the mute ends; `null` while [muted] means until unmuted.
  final DateTime? mutedUntil;

  /// The read-only chat for messages from the ChatWBee team: a group the
  /// server made (`createdBy: "system"`), with the user as its only member
  /// (MOBILE_INTEGRATION §7 "The ChatWBee chat").
  final bool isSystem;

  /// One-to-one: the user blocked the other person (MOBILE_INTEGRATION §6
  /// "Blocking"), so the chat stays off the list and takes no messages or
  /// calls. It doesn't say when the other person blocked the user.
  final bool isBlocked;

  /// How long new messages last, in seconds; 0 when they stay
  /// (MOBILE_INTEGRATION §7 "Disappearing messages"). Shown as a timer by
  /// the chat's name.
  final int disappearingSeconds;

  const Chat({
    required this.id,
    required this.user,
    this.isGroup = false,
    this.lastMessage,
    this.lastReaction,
    this.lastActivity,
    this.unreadCount = 0,
    this.isPinned = false,
    this.isFavourite = false,
    this.isTyping = false,
    this.members = const [],
    this.role = GroupRole.member,
    this.adminOnlyMessaging = false,
    this.muted = false,
    this.mutedUntil,
    this.isSystem = false,
    this.isBlocked = false,
    this.disappearingSeconds = 0,
  });

  /// New messages in it disappear after a while.
  bool get isDisappearing => disappearingSeconds > 0;

  /// The timer, as the info screen offers it.
  Disappearing get disappearing => Disappearing.ofSeconds(disappearingSeconds);

  /// "Delete chat" clears the user's copy: one-to-one chats and the
  /// ChatWBee chat only. A group is left with "Exit group" instead.
  bool get canDelete => !isGroup || isSystem;

  /// Muted now: its messages come without a sound or a notification, and
  /// its unread messages don't count in the app's badge.
  bool get isMuted {
    final until = mutedUntil;
    return muted && (until == null || until.isAfter(clock.now()));
  }

  /// For sorting: the newest message, else when the chat changed.
  DateTime get time =>
      lastMessage?.time ??
      lastActivity ??
      DateTime.fromMillisecondsSinceEpoch(0);

  bool get isAdmin => role == GroupRole.admin;

  /// Groups with admin-only messaging stop members from sending, and only
  /// the ChatWBee team writes in its chat.
  bool get canSend => !isSystem && (!isGroup || !adminOnlyMessaging || isAdmin);

  /// Another [lastMessage] is newer than the [lastReaction], which goes.
  /// With [dropLastMessage] it shows none, e.g. as it disappeared.
  Chat copyWith({
    Message? lastMessage,
    bool dropLastMessage = false,
    LastReaction? lastReaction,
    int? unreadCount,
    bool? isPinned,
    bool? isFavourite,
    bool? isTyping,
    bool? isBlocked,
    int? disappearingSeconds,
  }) => Chat(
    id: id,
    user: user,
    isGroup: isGroup,
    lastMessage: dropLastMessage ? null : lastMessage ?? this.lastMessage,
    lastReaction:
        lastReaction ??
        (lastMessage == null || lastMessage.id == this.lastMessage?.id
            ? this.lastReaction
            : null),
    lastActivity: lastActivity,
    unreadCount: unreadCount ?? this.unreadCount,
    isPinned: isPinned ?? this.isPinned,
    isFavourite: isFavourite ?? this.isFavourite,
    isTyping: isTyping ?? this.isTyping,
    members: members,
    role: role,
    adminOnlyMessaging: adminOnlyMessaging,
    muted: muted,
    mutedUntil: mutedUntil,
    isSystem: isSystem,
    isBlocked: isBlocked ?? this.isBlocked,
    disappearingSeconds: disappearingSeconds ?? this.disappearingSeconds,
  );

  /// Muted [until] a time, or until unmuted; or not muted.
  Chat withMute({required bool muted, DateTime? until}) => Chat(
    id: id,
    user: user,
    isGroup: isGroup,
    lastMessage: lastMessage,
    lastReaction: lastReaction,
    lastActivity: lastActivity,
    unreadCount: unreadCount,
    isPinned: isPinned,
    isFavourite: isFavourite,
    isTyping: isTyping,
    members: members,
    role: role,
    adminOnlyMessaging: adminOnlyMessaging,
    muted: muted,
    mutedUntil: muted ? until : null,
    isSystem: isSystem,
    isBlocked: isBlocked,
    disappearingSeconds: disappearingSeconds,
  );
}

/// A group's details and members (`GET /groups/{groupId}`).
class GroupInfo {
  final String id;
  final String name;
  final String? avatarUrl;
  final bool adminOnlyMessaging;

  /// Only the creator can delete the group.
  final String? createdBy;
  final List<ChatMember> members;

  const GroupInfo({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.adminOnlyMessaging = false,
    this.createdBy,
    this.members = const [],
  });

  factory GroupInfo.fromJson(Map<String, dynamic> json) {
    final id = (json['groupId'] ?? json['id']) as String;
    final name = (json['groupName'] as String?)?.trim() ?? '';
    return GroupInfo(
      id: id,
      name: name.isEmpty ? 'Group' : name,
      avatarUrl: pictureUrl(json['groupAvatarUrl']),
      adminOnlyMessaging: json['adminOnlyMessaging'] == true,
      createdBy: json['createdBy'] as String?,
      members: [
        for (final member in json['members'] as List? ?? const [])
          ChatMember.fromJson((member as Map).cast()),
      ],
    );
  }

  /// The group as a [User], for avatars and headers.
  User get asUser => User(id: id, name: name, photoUrl: avatarUrl);

  ChatMember? member(String userId) {
    for (final member in members) {
      if (member.user.id == userId) return member;
    }
    return null;
  }

  int get adminCount => members.where((m) => m.isAdmin).length;
}

/// One of the signed-in user's devices (`GET /devices`), or one that
/// logged out: it stays listed until it's removed.
class DeviceInfo {
  final String deviceId;
  final int? signalDeviceId;
  final String platform;
  final String? name;
  final DeviceRole role;
  final bool isCurrent;
  final DateTime? lastActiveAt;
  final DateTime? linkedAt;

  /// Logged out: it has no session, keys or push token any more.
  final bool signedOut;
  final DateTime? signedOutAt;

  const DeviceInfo({
    required this.deviceId,
    this.signalDeviceId,
    this.platform = 'other',
    this.name,
    this.role = DeviceRole.linked,
    this.isCurrent = false,
    this.lastActiveAt,
    this.linkedAt,
    this.signedOut = false,
    this.signedOutAt,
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
    signedOut: json['signedOut'] == true,
    signedOutAt: _time(json['signedOutAt']),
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

int? _int(Object? value) => (value as num?)?.toInt();
