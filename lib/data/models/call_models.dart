import 'models.dart';

/// Calls (MOBILE_INTEGRATION §11).
enum CallType {
  audio,
  video;

  static CallType parse(Object? value) => value == 'video' ? video : audio;

  bool get isVideo => this == video;
}

/// What `POST /calls/{callId}/activity` tells the admin call log. The
/// server sees connections and screen sharing in LiveKit itself, but not
/// these.
enum CallActivity {
  micMuted('mic_muted'),
  micUnmuted('mic_unmuted'),
  cameraOn('camera_on'),
  cameraOff('camera_off');

  const CallActivity(this.event);

  /// As the API spells it.
  final String event;

  static CallActivity mic({required bool on}) => on ? micUnmuted : micMuted;

  static CallActivity camera({required bool on}) => on ? cameraOn : cameraOff;
}

DateTime? _time(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;

bool _flag(Object? value) => value == true || value == 'true';

/// How to join a call's LiveKit room, from `POST /calls/start` or
/// `POST /calls/{callId}/join`.
class CallJoin {
  final String callId;
  final String roomName;
  final String livekitUrl;
  final String token;
  final CallType type;
  final bool isGroup;

  /// Someone else had started the call already.
  final bool wasRunning;

  const CallJoin({
    required this.callId,
    required this.livekitUrl,
    required this.token,
    this.roomName = '',
    this.type = CallType.audio,
    this.isGroup = false,
    this.wasRunning = false,
  });

  factory CallJoin.fromJson(
    Map<String, dynamic> json, {
    bool wasRunning = false,
  }) => CallJoin(
    callId: json['callId'] as String,
    roomName: json['roomName'] as String? ?? '',
    livekitUrl: json['livekitUrl'] as String,
    token: json['token'] as String,
    type: CallType.parse(json['callType']),
    isGroup: _flag(json['isGroupCall']),
    wasRunning: wasRunning,
  );
}

/// A call's status (`GET /calls/{callId}`, `GET /chats/{chatId}/active-call`).
class CallInfo {
  final String callId;
  final String? chatId;
  final CallType type;
  final bool isGroup;
  final String? callerId;
  final String? callerName;

  /// `ringing`, `ongoing`, `ended` or `declined`.
  final String status;
  final DateTime? createdAt;
  final DateTime? answeredAt;
  final DateTime? endedAt;

  const CallInfo({
    required this.callId,
    this.chatId,
    this.type = CallType.audio,
    this.isGroup = false,
    this.callerId,
    this.callerName,
    this.status = 'ended',
    this.createdAt,
    this.answeredAt,
    this.endedAt,
  });

  factory CallInfo.fromJson(Map<String, dynamic> json) => CallInfo(
    callId: json['callId'] as String,
    chatId: json['chatId'] as String?,
    type: CallType.parse(json['callType']),
    isGroup: _flag(json['isGroupCall']),
    callerId: json['callerId'] as String?,
    callerName: json['callerName'] as String?,
    status: json['status'] as String? ?? 'ended',
    createdAt: _time(json['createdAt']),
    answeredAt: _time(json['answeredAt']),
    endedAt: _time(json['endedAt']),
  );

  bool get isRinging => status == 'ringing';

  /// Ringing or ongoing: it can still be answered or joined.
  bool get isLive => status == 'ringing' || status == 'ongoing';

  /// Still worth ringing for: a 1:1 call nobody has picked up (on another
  /// of the user's phones, say), or a group call that goes on.
  bool get canAnswer => isGroup ? isLive : isRinging;

  /// Over without anyone answering or the user declining.
  bool get wasMissed => answeredAt == null && status != 'declined';
}

/// Someone on a call, and where they are with it.
class CallParticipantInfo {
  final String userId;
  final String name;

  /// `ringing`, `joined`, `left`, `declined` or `missed`.
  final String status;

  const CallParticipantInfo({
    required this.userId,
    required this.name,
    required this.status,
  });

  factory CallParticipantInfo.fromJson(Map<String, dynamic> json) {
    final id = json['userId'] as String;
    final name = (json['name'] as String?)?.trim() ?? '';
    return CallParticipantInfo(
      userId: id,
      name: name.isEmpty ? id : name,
      status: json['status'] as String? ?? '',
    );
  }

  bool get isJoined => status == 'joined';
}

enum CallLogStatus {
  completed,
  missed,
  declined,
  ringing,
  ongoing;

  static CallLogStatus parse(Object? value) => values.firstWhere(
    (status) => status.name == value,
    orElse: () => completed,
  );
}

/// A row of the recents list (`GET /calls/history`).
class CallLogEntry {
  final String callId;
  final String chatId;
  final CallType type;
  final bool isGroup;
  final bool outgoing;
  final CallLogStatus status;
  final DateTime time;
  final DateTime? answeredAt;
  final DateTime? endedAt;

  /// Group calls: the group's name and photo.
  final String? groupName;
  final String? groupAvatarUrl;

  /// 1:1 calls: the other person.
  final List<User> others;

  const CallLogEntry({
    required this.callId,
    required this.chatId,
    required this.time,
    this.type = CallType.audio,
    this.isGroup = false,
    this.outgoing = false,
    this.status = CallLogStatus.completed,
    this.answeredAt,
    this.endedAt,
    this.groupName,
    this.groupAvatarUrl,
    this.others = const [],
  });

  factory CallLogEntry.fromJson(Map<String, dynamic> json) => CallLogEntry(
    callId: json['callId'] as String,
    chatId: json['chatId'] as String? ?? '',
    type: CallType.parse(json['callType']),
    isGroup: _flag(json['isGroupCall']),
    outgoing: json['direction'] == 'outgoing',
    status: CallLogStatus.parse(json['status']),
    time: _time(json['createdAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
    answeredAt: _time(json['answeredAt']),
    endedAt: _time(json['endedAt']),
    groupName: json['groupName'] as String?,
    groupAvatarUrl: pictureUrl(json['groupAvatarUrl']),
    others: [
      for (final other in json['otherParticipants'] as List? ?? const [])
        if (other is Map) User.fromJson(other.cast()),
    ],
  );

  /// Who the call was with, as a [User] for avatars: the group, or the
  /// other person.
  User get peer {
    if (isGroup || others.isEmpty) {
      final name = groupName?.trim() ?? '';
      return User(
        id: chatId,
        name: name.isEmpty ? 'Group call' : name,
        photoUrl: groupAvatarUrl,
      );
    }
    return others.first;
  }

  /// Not answered, and not by the user's choice.
  bool get isMissed =>
      !outgoing &&
      (status == CallLogStatus.missed || status == CallLogStatus.declined);

  /// How long it lasted, for answered calls that have ended.
  Duration? get duration {
    final answered = answeredAt, ended = endedAt;
    if (answered == null || ended == null || ended.isBefore(answered)) {
      return null;
    }
    return ended.difference(answered);
  }
}

/// A call ringing this device, from a `call_incoming` push (msg_type 20)
/// or the VoIP push. All push values are strings.
class IncomingCall {
  final String callId;
  final String? chatId;
  final CallType type;
  final bool isGroup;
  final String callerId;
  final String callerName;

  /// The group's name for group calls.
  final String? chatTitle;

  /// The group photo for group calls, else the caller's.
  /// Never the caller's in a group call: the push isn't made for each
  /// member, so it has it even for those the caller blocked
  /// (MOBILE_INTEGRATION §6 "Blocking").
  final String? imageUrl;

  const IncomingCall({
    required this.callId,
    required this.callerId,
    required this.callerName,
    this.chatId,
    this.type = CallType.audio,
    this.isGroup = false,
    this.chatTitle,
    this.imageUrl,
  });

  /// `null` if [data] has no call id.
  static IncomingCall? fromPush(Map<String, Object?> data) {
    String? text(String key) {
      final value = data[key];
      if (value == null) return null;
      final string = '$value'.trim();
      return string.isEmpty || string == 'null' ? null : string;
    }

    final callId = text('callId');
    if (callId == null) return null;
    final callerId = text('callerId') ?? text('senderId') ?? '';
    final isGroup = _flag(data['isGroupCall']) || _flag(data['isGroup']);
    return IncomingCall(
      callId: callId,
      chatId: text('chatId'),
      type: CallType.parse(text('callType')),
      isGroup: isGroup,
      callerId: callerId,
      callerName: text('callerName') ?? text('senderName') ?? callerId,
      chatTitle: text('chatTitle'),
      imageUrl: isGroup
          ? text('callerImageUrl')
          : text('callerImageUrl') ?? text('callerProfileImageUrl'),
    );
  }

  /// What the call screen shows: the group, or the caller.
  User get peer => isGroup
      ? User(
          id: chatId ?? callId,
          name: chatTitle ?? callerName,
          photoUrl: imageUrl,
        )
      : User(id: callerId, name: callerName, photoUrl: imageUrl);

  /// Kept with the system call UI, to answer from it later.
  Map<String, Object?> toExtra() => {
    'callId': callId,
    'chatId': chatId,
    'callType': type.name,
    'isGroupCall': isGroup,
    'callerId': callerId,
    'callerName': callerName,
    'chatTitle': chatTitle,
    'callerImageUrl': imageUrl,
  };
}

/// A page of [CallLogEntry]s, newest first.
class CallHistoryPage {
  final List<CallLogEntry> calls;

  /// Pass as `before` for the next page; `null` on the last one.
  final int? nextCursor;

  const CallHistoryPage(this.calls, {this.nextCursor});
}

/// Where a call's audio plays.
enum AudioRoute {
  earpiece,
  wired,
  speaker,
  bluetooth;

  static AudioRoute? parse(Object? name) {
    for (final route in values) {
      if (route.name == name) return route;
    }
    return null;
  }
}

/// Where a call's audio can play, and where it does now.
class AudioRoutes {
  final List<AudioRoute> available;
  final AudioRoute? current;

  /// The Bluetooth headset's name, if the phone lets the app see it.
  final String? bluetoothName;

  const AudioRoutes({
    required this.available,
    this.current,
    this.bluetoothName,
  });

  factory AudioRoutes.fromMap(Map<Object?, Object?> map) => AudioRoutes(
    available: [
      for (final name in map['available'] as List? ?? const [])
        ?AudioRoute.parse(name),
    ],
    current: AudioRoute.parse(map['current']),
    bluetoothName: map['bluetoothName'] as String?,
  );

  /// A Bluetooth headset is there: the output is picked from a list, as on
  /// WhatsApp, rather than the speaker turned on and off.
  bool get hasBluetooth => available.contains(AudioRoute.bluetooth);

  /// Where the audio goes off the speaker: a headset, else the earpiece.
  AudioRoute get offSpeaker => hasBluetooth
      ? AudioRoute.bluetooth
      : available.contains(AudioRoute.wired)
      ? AudioRoute.wired
      : AudioRoute.earpiece;

  AudioRoutes withCurrent(AudioRoute route) => AudioRoutes(
    available: available,
    current: route,
    bluetoothName: bluetoothName,
  );

  @override
  bool operator ==(Object other) =>
      other is AudioRoutes &&
      other.current == current &&
      other.bluetoothName == bluetoothName &&
      other.available.length == available.length &&
      other.available.indexed.every((e) => available[e.$1] == e.$2);

  @override
  int get hashCode =>
      Object.hash(current, bluetoothName, Object.hashAll(available));
}
