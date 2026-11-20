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

  User copyWith({String? photoUrl}) => User(
    id: id,
    name: name,
    isOnline: isOnline,
    about: about,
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

/// The signed-in user's own profile and approval status.
class Account {
  final User user;
  final AccountStatus status;

  /// Why the account was rejected or suspended, when an admin gave a reason.
  final String? statusReason;

  const Account({required this.user, required this.status, this.statusReason});

  bool get isApproved => status == AccountStatus.approved;

  /// Reads the API's `SelfUser` object. [fallbackStatus] is used when the
  /// user object has no `accountStatus` of its own.
  factory Account.fromJson(
    Map<String, dynamic> json, {
    Object? fallbackStatus,
  }) => Account(
    user: User.fromJson(json),
    status: AccountStatus.parse(json['accountStatus'] ?? fallbackStatus),
    statusReason: json['statusReason'] as String?,
  );

  Map<String, dynamic> toJson() => {
    ...user.toJson(),
    'accountStatus': status.name,
    'statusReason': statusReason,
  };

  Account copyWith({User? user}) => Account(
    user: user ?? this.user,
    status: status,
    statusReason: statusReason,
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

enum MessageStatus { sending, sent, delivered, read }

class Message {
  final String id;
  final String text;
  final DateTime time;
  final bool isMe;
  final MessageStatus status;

  const Message({
    required this.id,
    required this.text,
    required this.time,
    required this.isMe,
    this.status = MessageStatus.read,
  });

  Message copyWith({MessageStatus? status}) => Message(
    id: id,
    text: text,
    time: time,
    isMe: isMe,
    status: status ?? this.status,
  );
}

class Chat {
  final String id;
  final User user;
  final List<Message> messages;
  final int unreadCount;
  final bool isPinned;
  final bool isTyping;

  const Chat({
    required this.id,
    required this.user,
    required this.messages,
    this.unreadCount = 0,
    this.isPinned = false,
    this.isTyping = false,
  });

  Message get lastMessage => messages.last;

  Chat copyWith({
    List<Message>? messages,
    int? unreadCount,
    bool? isPinned,
    bool? isTyping,
  }) => Chat(
    id: id,
    user: user,
    messages: messages ?? this.messages,
    unreadCount: unreadCount ?? this.unreadCount,
    isPinned: isPinned ?? this.isPinned,
    isTyping: isTyping ?? this.isTyping,
  );
}
