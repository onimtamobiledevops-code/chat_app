import 'models.dart';

/// A text or a photo that the poster's contacts can see for 24 hours
/// (MOBILE_INTEGRATION §6, Statuses). Not end-to-end encrypted: the server
/// and the community's admins can see it.
class StatusUpdate {
  final String id;
  final String userId;
  final bool isPhoto;

  /// The text, or the photo's caption.
  final String? text;

  /// A text status's background colour, as 0xAARRGGBB: the fallback when
  /// it has a [look].
  final int? background;

  /// A text status's background look, e.g. `sunset`, if it has one.
  final String? look;

  /// A text status's font, e.g. `classic`.
  final String? font;

  final DateTime createdAt;
  final DateTime expiresAt;

  /// The user's own: how many have seen it.
  final int viewCount;

  /// Someone else's: whether the user has seen it.
  final bool viewed;

  const StatusUpdate({
    required this.id,
    required this.userId,
    this.isPhoto = false,
    this.text,
    this.background,
    this.look,
    this.font,
    required this.createdAt,
    required this.expiresAt,
    this.viewCount = 0,
    this.viewed = false,
  });

  factory StatusUpdate.fromJson(Map<String, dynamic> json) {
    final text = (json['text'] ?? json['caption']) as String?;
    return StatusUpdate(
      id: json['statusId'] as String,
      userId: json['userId'] as String? ?? '',
      isPhoto: json['type'] == 'image',
      text: text == null || text.trim().isEmpty ? null : text,
      background: parseHexColor(json['backgroundColor']),
      look: json['background'] as String?,
      font: json['font'] as String?,
      createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
      expiresAt: DateTime.parse(json['expiresAt'] as String).toLocal(),
      viewCount: (json['viewCount'] as num?)?.toInt() ?? 0,
      viewed: json['viewed'] == true,
    );
  }

  bool isLiveAt(DateTime now) => expiresAt.isAfter(now);

  StatusUpdate copyWith({bool? viewed, int? viewCount}) => StatusUpdate(
    id: id,
    userId: userId,
    isPhoto: isPhoto,
    text: text,
    background: background,
    look: look,
    font: font,
    createdAt: createdAt,
    expiresAt: expiresAt,
    viewCount: viewCount ?? this.viewCount,
    viewed: viewed ?? this.viewed,
  );
}

/// Someone's live statuses, oldest first.
class PersonStatus {
  final User user;
  final List<StatusUpdate> updates;

  const PersonStatus({required this.user, required this.updates});

  factory PersonStatus.fromJson(Map<String, dynamic> json) => PersonStatus(
    user: User.fromJson(json),
    updates: StatusFeed._updates(json['statuses']),
  );

  bool get hasUnviewed => updates.any((update) => !update.viewed);
  DateTime get latestAt => updates.last.createdAt;

  /// Where to start watching: the first one not seen yet.
  int get firstUnviewed {
    final at = updates.indexWhere((update) => !update.viewed);
    return at < 0 ? 0 : at;
  }
}

/// `GET /statuses`: the user's own live statuses and those of the people
/// who have the user in their contacts.
class StatusFeed {
  /// Oldest first.
  final List<StatusUpdate> mine;
  final List<PersonStatus> people;

  const StatusFeed({this.mine = const [], this.people = const []});

  static const none = StatusFeed();

  factory StatusFeed.fromJson(Map<String, dynamic> json) => StatusFeed(
    mine: _updates(json['mine']),
    people: [
      for (final person in json['contacts'] as List? ?? const [])
        if (person is Map)
          PersonStatus.fromJson(person.cast<String, dynamic>()),
    ].where((person) => person.updates.isNotEmpty).toList(),
  );

  static List<StatusUpdate> _updates(Object? list) => [
    for (final update in list is List ? list : const [])
      if (update is Map) StatusUpdate.fromJson(update.cast<String, dynamic>()),
  ];

  StatusUpdate? find(String statusId) {
    for (final update in [
      ...mine,
      for (final person in people) ...person.updates,
    ]) {
      if (update.id == statusId) return update;
    }
    return null;
  }

  bool isMine(String statusId) => mine.any((update) => update.id == statusId);

  /// Only the [keep] ones, and only people with some left.
  StatusFeed where(bool Function(StatusUpdate update) keep) => StatusFeed(
    mine: mine.where(keep).toList(),
    people: [
      for (final person in people)
        if (person.updates.any(keep))
          PersonStatus(
            user: person.user,
            updates: person.updates.where(keep).toList(),
          ),
    ],
  );

  StatusFeed liveAt(DateTime now) => where((update) => update.isLiveAt(now));

  StatusFeed without(String statusId) =>
      where((update) => update.id != statusId);

  StatusFeed map(StatusUpdate Function(StatusUpdate update) change) =>
      StatusFeed(
        mine: mine.map(change).toList(),
        people: [
          for (final person in people)
            PersonStatus(
              user: person.user,
              updates: person.updates.map(change).toList(),
            ),
        ],
      );

  StatusFeed withMine(StatusUpdate update) =>
      StatusFeed(mine: [...mine, update], people: people);

  /// When the next one's time is up.
  DateTime? get nextExpiry {
    DateTime? next;
    for (final update in [
      ...mine,
      for (final person in people) ...person.updates,
    ]) {
      if (next == null || update.expiresAt.isBefore(next)) {
        next = update.expiresAt;
      }
    }
    return next;
  }
}

/// Someone who has seen one of the user's statuses.
class StatusViewer {
  final User user;
  final DateTime? viewedAt;

  const StatusViewer({required this.user, this.viewedAt});

  /// The person's fields may sit in the entry or in its `user`.
  factory StatusViewer.fromJson(Map<String, dynamic> json) {
    final person = json['user'];
    final at = json['viewedAt'] ?? json['createdAt'];
    return StatusViewer(
      user: User.fromJson(
        person is Map ? person.cast<String, dynamic>() : json,
      ),
      viewedAt: at is String ? DateTime.tryParse(at)?.toLocal() : null,
    );
  }
}

/// `#RRGGBB` as 0xFFRRGGBB.
int? parseHexColor(Object? value) {
  if (value is! String) return null;
  final hex = value.startsWith('#') ? value.substring(1) : value;
  if (hex.length != 6) return null;
  final rgb = int.tryParse(hex, radix: 16);
  return rgb == null ? null : 0xFF000000 | rgb;
}

/// 0xAARRGGBB as `#RRGGBB`.
String hexColor(int argb) =>
    '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
