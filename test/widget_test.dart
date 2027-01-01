import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chat_app/features/chats/view/home_screen.dart';
import 'package:chat_app/features/settings/view/theme_screen.dart';
import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/media/sharer.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/theme/app_theme.dart';
import 'package:chat_app/core/theme/theme_mode_provider.dart';
import 'package:chat_app/data/models/call_models.dart';
import 'package:chat_app/data/models/call_key.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/auth_repository.dart';
import 'package:chat_app/data/repositories/blocks_repository.dart';
import 'package:chat_app/data/repositories/calls_repository.dart';
import 'package:chat_app/core/utils/screen_security.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/repositories/groups_repository.dart';
import 'package:chat_app/data/repositories/privacy_repository.dart';
import 'package:chat_app/data/sources/favourites_store.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:chat_app/features/auth/providers/auth_provider.dart';
import 'package:chat_app/features/auth/providers/face_check.dart';
import 'package:chat_app/features/calls/providers/call_history_provider.dart';
import 'package:chat_app/features/calls/providers/call_provider.dart';
import 'package:chat_app/features/calls/services/call_alerts.dart';
import 'package:chat_app/features/calls/services/call_media.dart';
import 'package:chat_app/features/calls/services/ringback.dart';
import 'package:chat_app/features/calls/view/call_parts.dart';
import 'package:chat_app/features/calls/view/call_screen.dart';
import 'package:chat_app/features/chats/providers/chats_provider.dart';
import 'package:chat_app/features/chats/widgets/chat_tile.dart';
import 'package:chat_app/features/contacts/providers/contacts_provider.dart';
import 'package:chat_app/features/conversation/providers/conversation_provider.dart';
import 'package:chat_app/features/conversation/providers/message_marks_provider.dart';
import 'package:chat_app/features/conversation/view/chat_media_screen.dart';
import 'package:chat_app/features/conversation/view/chat_screen.dart';
import 'package:chat_app/features/conversation/view/contact_info_screen.dart';
import 'package:chat_app/features/conversation/view/disappearing_messages_screen.dart';
import 'package:chat_app/features/conversation/view/forward_screen.dart';
import 'package:chat_app/features/conversation/view/media_preview_screen.dart';
import 'package:chat_app/features/conversation/view/photo_gallery_screen.dart';
import 'package:chat_app/features/conversation/view/starred_messages_screen.dart';
import 'package:chat_app/features/conversation/view/video_player_screen.dart';
import 'package:chat_app/core/media/voice_recorder.dart';
import 'package:chat_app/features/conversation/widgets/album_bubble.dart';
import 'package:chat_app/features/conversation/widgets/attach_sheet.dart';
import 'package:chat_app/features/conversation/widgets/attachment_view.dart';
import 'package:chat_app/features/conversation/widgets/message_input.dart';
import 'package:chat_app/features/conversation/widgets/view_once.dart';
import 'package:chat_app/features/conversation/widgets/swipe_to_reply.dart';
import 'package:chat_app/features/conversation/widgets/voice_note_view.dart';
import 'package:chat_app/features/conversation/widgets/link_preview_bubble.dart';
import 'package:chat_app/features/conversation/widgets/message_bubble.dart';
import 'package:chat_app/features/conversation/widgets/pinned_bar.dart';
import 'package:chat_app/features/conversation/widgets/select_mode.dart';
import 'package:chat_app/features/conversation/widgets/forward_button.dart';
import 'package:chat_app/features/groups/view/group_info_screen.dart';
import 'package:chat_app/features/presence/presence.dart';
import 'package:chat_app/features/presence/presence_heartbeat.dart';
import 'package:chat_app/features/realtime/realtime.dart';
import 'package:chat_app/features/links/link_previews.dart';
import 'package:chat_app/features/notices/notices_provider.dart';
import 'package:chat_app/features/links/page_previews.dart';
import 'package:chat_app/features/status/providers/statuses_provider.dart';
import 'package:chat_app/features/status/view/status_screen.dart';
import 'package:chat_app/features/status/view/status_style.dart';
import 'package:chat_app/features/status/view/status_viewer_screen.dart';
import 'package:chat_app/core/notifications/delivered_notifications.dart';
import 'package:chat_app/core/notifications/message_notifications.dart';
import 'package:chat_app/core/notifications/push_notification_service.dart';
import 'package:chat_app/features/push/push_handler.dart';
import 'package:chat_app/features/settings/view/settings_screen.dart';
import 'package:chat_app/features/share_in/share_to_screen.dart';
import 'package:chat_app/features/share_in/shared_in.dart';
import 'package:chat_app/main.dart';
import 'package:chat_app/shared/widgets/app_logo.dart';
import 'package:chat_app/shared/widgets/avatar.dart';
import 'package:chat_app/shared/widgets/status_ticks.dart';
import 'package:clock/clock.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_face_liveness/flutter_face_liveness.dart'
    show DetectionStatus, LivenessAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'call_fakes.dart';
import 'fake_chats.dart';
import 'fake_realtime.dart';
import 'fake_statuses.dart';

/// Stands in for Firebase Phone Auth and the ChatWBee API, including the
/// server-side App PIN and device linking.
class FakeAuthRepository implements AuthRepository {
  static const validCode = '123456';
  static const oneTimePin = '5093';

  FakeAuthRepository({
    this.status = AccountStatus.approved,
    this.role = DeviceRole.primary,
  });

  /// A phone that already signed in and chose [pin], as on app start.
  FakeAuthRepository.signedIn({required String this.pin})
    : status = AccountStatus.approved,
      role = DeviceRole.primary,
      serverPinStatus = PinStatus.locked,
      codeSentTo = '+94771234567',
      _signedIn = true;

  /// What the server reports on the next sign-in or refresh.
  AccountStatus status;
  DeviceRole role;
  PinStatus serverPinStatus = PinStatus.oneTimePinRequired;
  LinkStatus linkStatus = LinkStatus.pending;
  OtpMethod method = OtpMethod.firebase;

  String? codeSentTo;

  /// Why no code is sent, e.g. too many requested.
  AuthException? codeError;

  /// How many codes were asked for.
  int codeRequests = 0;
  SignUpDetails? signUp;

  /// `false`: the number never signed up, so a log-in finds no account.
  bool hasAccount = true;

  /// The community an admin approved the account into.
  Community? community;

  /// This device's PIN on the server.
  String? pin;

  /// After a wrong PIN the server answers with an empty app.
  bool emptyMode = false;

  /// The next unlock answers `429 pin_temporarily_blocked`.
  bool blockNextUnlock = false;
  int locks = 0;
  bool startedOver = false;
  bool _signedIn = false;
  final _authErrors = StreamController<ApiException>.broadcast();

  bool get isSignedIn => _signedIn;

  /// The primary scans the QR code and approves.
  void approveLink() {
    linkStatus = LinkStatus.approved;
    role = DeviceRole.linked;
    serverPinStatus = PinStatus.createPin;
  }

  Account get _account => Account(
    user: User(
      id: codeSentTo!,
      name: signUp?.name ?? 'Demo User',
      isOnline: true,
    ),
    status: status,
    device: DeviceStatus(
      signalDeviceId: 1,
      role: role,
      pinStatus: serverPinStatus,
    ),
    community: community,
  );

  @override
  Stream<ApiException> get authErrors => _authErrors.stream;

  /// Makes starting fail, e.g. when the server can't be reached.
  Object? restoreError;
  int restores = 0;

  /// While set, starting waits for it.
  Completer<void>? restoreHeld;

  @override
  Future<Account?> restoreSession() async {
    restores++;
    await restoreHeld?.future;
    final error = restoreError;
    if (error != null) throw error;
    return _signedIn ? _account : null;
  }

  @override
  Future<Account> refreshAccount() async => _account;

  @override
  Future<void> sendCode(
    String phoneNumber, {
    SentCode? resend,
    required void Function(SentCode code) onCodeSent,
    required void Function(PhoneCredential credential) onVerified,
    required void Function(AuthException error) onFailed,
  }) async {
    codeRequests++;
    final error = codeError;
    if (error != null) return onFailed(error);
    codeSentTo = phoneNumber;
    onCodeSent(
      SentCode(
        phoneNumber: phoneNumber,
        method: method,
        resendAfter: Duration(seconds: method == OtpMethod.sms ? 60 : 30),
      ),
    );
  }

  @override
  PhoneCredential credentialFromCode(SentCode sent, String smsCode) =>
      PhoneCredential(smsCode);

  @override
  Future<Account> signIn(
    PhoneCredential credential, {
    SignUpDetails? signUp,
  }) async {
    if (credential.raw != validCode) {
      throw const AuthException('That code is incorrect. Please try again.');
    }
    if (signUp == null && !hasAccount) {
      throw const AuthException(
        'No account found for this number. Please sign up.',
        code: 'account_not_found',
      );
    }
    this.signUp = signUp;
    _signedIn = true;
    return _account;
  }

  @override
  Future<void> signOut() => clearLocalSession();

  @override
  Future<void> clearLocalSession() async {
    _signedIn = false;
    pin = null;
    serverPinStatus = PinStatus.oneTimePinRequired;
  }

  @override
  Future<PinStatus> enterOneTimePin(String pin) async {
    if (pin != oneTimePin) {
      throw const AuthException(
        'That PIN is incorrect. 4 tries left.',
        code: 'one_time_pin_incorrect',
      );
    }
    return serverPinStatus = PinStatus.createPin;
  }

  @override
  Future<Account> createPin(String pin) async {
    this.pin = pin;
    serverPinStatus = PinStatus.unlocked;
    return _account;
  }

  @override
  Future<Account> unlock(String pin) async {
    if (blockNextUnlock) {
      final error = ApiException(
        'Too many wrong PINs. Try again in 15 minutes.',
        statusCode: 429,
        code: 'pin_temporarily_blocked',
        body: {
          'blockedUntil': DateTime.now()
              .add(const Duration(minutes: 15))
              .toUtc()
              .toIso8601String(),
        },
      );
      _authErrors.add(error);
      throw error;
    }
    emptyMode = pin != this.pin;
    serverPinStatus = PinStatus.unlocked;
    return _account;
  }

  @override
  Future<void> lock() async {
    locks++;
    serverPinStatus = PinStatus.locked;
  }

  @override
  Future<DeviceLink> requestLink() async => DeviceLink(
    linkId: 'link-1',
    qrCode: 'chatwbee://link?v=1&id=link-1&key=AAAA',
    expiresAt: DateTime.now().add(const Duration(minutes: 10)),
  );

  @override
  Future<DeviceLink> checkLink(String linkId) async =>
      DeviceLink(linkId: linkId, status: linkStatus);

  @override
  Future<Account> startOver() async {
    startedOver = true;
    role = DeviceRole.primary;
    return _account;
  }
}

/// Stands in for the Signal keys and message history: [next] is what the
/// check after unlocking finds.
class FakeE2eeRepository extends E2eeRepository {
  FakeE2eeRepository({this.next = const E2eeReady(), this.auth})
    : super(
        api: _okApi(),
        sessionStorage: SessionStorage(),
        storeVault: MemoryVault(),
        cacheVault: MemoryVault(),
      );

  E2eeState next;

  /// Restoring a pending device makes it the primary on the server.
  final FakeAuthRepository? auth;
  String? setUpWith;
  String? restoredWith;
  bool wiped = false;

  /// The primary's keyring was kept for logging in again.
  bool keptKeyring = false;

  /// [forgetKeptKeyrings] for one account, or ("all") for every one.
  String? forgotKeptKeyrings;

  /// Thrown by [restore] instead, e.g. too many tries.
  E2eeException? restoreError;

  static const recoveryCode = 'K7QF9-M2XHV-4TPJ8-C3WDR-N6YB0-A5ZE1';

  /// When contacts' security codes changed, by user id.
  final changedCodes = StreamController<Map<String, List<DateTime>>>();

  @override
  Stream<Map<String, List<DateTime>>> codeChanges() => changedCodes.stream;

  @override
  Future<E2eeState> bootstrap(Account account) async => next;

  @override
  Future<void> setUpHistory(Account account, String code) async {
    setUpWith = code;
    next = const E2eeReady();
  }

  @override
  Future<void> restore(
    Account account,
    String typedCode, {
    required bool becomePrimary,
  }) async {
    final error = restoreError;
    if (error != null) throw error;
    if (typedCode != recoveryCode) {
      throw const E2eeException(
        "That recovery code isn't right. 4 tries left.",
        code: 'recovery_code_incorrect',
      );
    }
    restoredWith = typedCode;
    if (becomePrimary) auth?.role = DeviceRole.primary;
    next = const E2eeReady();
  }

  @override
  Future<void> resetHistory(Account account) async {
    next = const E2eeNeedsRecoverySetup();
  }

  @override
  Future<void> forgetHistory(String userId) async {}

  @override
  Future<bool> isSetUp(String userId) async => true;

  @override
  Future<void> wipe() async => wiped = true;

  @override
  Future<void> keepKeyringThroughLogout(Account account) async =>
      keptKeyring = true;

  @override
  Future<void> forgetKeptKeyrings({String? userId}) async =>
      forgotKeptKeyrings = userId ?? 'all';
}

class _FakeAddressBook implements AddressBook {
  _FakeAddressBook(this.contacts, {this.allowed = true});

  final List<LocalContact> contacts;
  bool allowed;
  var asked = 0;

  @override
  Future<bool> requestAccess() async {
    asked++;
    return allowed;
  }

  @override
  Future<bool> hasAccess() async => allowed;

  @override
  Future<List<LocalContact>> read() async => contacts;

  @override
  Stream<void> get changes => const Stream.empty();
}

/// Answers every request with success, e.g. presence updates.
ApiClient _okApi() => ApiClient(
  httpClient: MockClient(
    (_) async => http.Response(jsonEncode({'success': true}), 200),
  ),
);

/// The way to ChatWBee, which can be cut. Counts the notices asked for:
/// the app asks for them to try again.
class _Line {
  bool down = false;
  int notices = 0;

  /// While set, requests wait for it.
  Completer<void>? held;

  late final api = ApiClient(
    httpClient: MockClient((request) async {
      if (request.url.path.endsWith('/notices')) notices++;
      await held?.future;
      if (down) throw http.ClientException('No route to host');
      return http.Response(jsonEncode({'success': true, 'notices': []}), 200);
    }),
  );
}

/// The chat list or a chat's messages, unless they fail.
class _Unanswered extends DummyChatRepository {
  _Unanswered() : super(DummyChatSource());

  Object? listError;
  Object? messagesError;

  @override
  Future<List<Chat>> fetchChats() async {
    final error = listError;
    if (error != null) throw error;
    return super.fetchChats();
  }

  @override
  Future<MessagePage> fetchMessages(String chatId, {int? before}) async {
    final error = messagesError;
    if (error != null) throw error;
    return super.fetchMessages(chatId, before: before);
  }
}

/// The API, saying who's online from [users] by id.
ApiClient _presenceApi(Map<String, Map<String, Object?>> users) => ApiClient(
  httpClient: MockClient((request) async {
    final path = request.url.pathSegments;
    if (request.method == 'GET' &&
        path.length >= 2 &&
        path[path.length - 2] == 'users') {
      final user = users[path.last];
      return user == null
          ? http.Response(jsonEncode({'success': false}), 404)
          : http.Response(jsonEncode({'success': true, 'user': user}), 200);
    }
    return http.Response(jsonEncode({'success': true}), 200);
  }),
);

/// The API, with a Firebase custom token for realtime updates (§13).
ApiClient _realtimeApi() => ApiClient(
  httpClient: MockClient(
    (request) async => http.Response(
      jsonEncode({
        'success': true,
        if (request.url.path.endsWith('/auth/firebase-token'))
          'token': 'custom-token',
      }),
      200,
    ),
  ),
);

/// The notifications iOS showed itself, for the app to remove.
class _ShownByPhone extends DeliveredNotifications {
  _ShownByPhone(this.notices);

  final List<DeliveredNotice> notices;
  final removed = <String>[];

  @override
  Future<List<DeliveredNotice>> list() async => [...notices];

  @override
  Future<void> remove(Iterable<String> ids) async {
    final gone = ids.toSet();
    removed.addAll(gone);
    notices.removeWhere((notice) => gone.contains(notice.id));
  }
}

/// Chats that can't be sent to the first [failing] times.
class _FlakyChats extends DummyChatRepository {
  _FlakyChats() : super(DummyChatSource());

  int failing = 0;

  /// What was to be sent, also when it failed.
  final tried = <Message>[];

  @override
  Future<Message> send(String chatId, Message message) async {
    tried.add(message);
    if (tried.length <= failing) {
      throw const ApiException("Can't reach ChatWBee.");
    }
    return super.send(chatId, message);
  }
}

/// One group, kept in memory, whose admin is the signed-in user.
class _FakeGroups extends GroupsRepository {
  _FakeGroups(this.chats) : super(ApiClient());

  final DummyChatRepository chats;
  final calls = <String>[];
  var group = GroupInfo(
    id: 'c6',
    name: 'Team Ballys',
    createdBy: '+94771234567',
    members: [
      const ChatMember(
        User(id: '+94771234567', name: 'Demo User'),
        role: GroupRole.admin,
      ),
      for (final user in DummyChatSource.users.take(2)) ChatMember(user),
    ],
  );

  GroupInfo _with(List<ChatMember> members, {bool? adminOnly}) => GroupInfo(
    id: group.id,
    name: group.name,
    createdBy: group.createdBy,
    adminOnlyMessaging: adminOnly ?? group.adminOnlyMessaging,
    members: members,
  );

  @override
  Future<GroupInfo> details(String groupId) async => group;

  @override
  Future<void> makeAdmin(String groupId, String userId) async {
    calls.add('makeAdmin $userId');
    group = _with([
      for (final m in group.members)
        m.user.id == userId ? ChatMember(m.user, role: GroupRole.admin) : m,
    ]);
  }

  @override
  Future<void> removeMember(String groupId, String userId) async {
    calls.add('remove $userId');
    group = _with([
      for (final m in group.members)
        if (m.user.id != userId) m,
    ]);
  }

  String? renamedTo;

  @override
  Future<void> updateSettings(
    String groupId, {
    String? name,
    bool? adminOnlyMessaging,
  }) async {
    if (name != null) {
      renamedTo = name;
      return;
    }
    calls.add('adminOnly $adminOnlyMessaging');
    group = _with(group.members, adminOnly: adminOnlyMessaging);
  }

  @override
  Future<void> leave(String groupId) async {
    calls.add('leave');
    chats.left(groupId);
  }
}

Future<FakeAuthRepository> _pumpApp(
  WidgetTester tester, {
  FakeAuthRepository? auth,
  FakeE2eeRepository? e2ee,
  ApiClient? api,
  AddressBook? addressBook,
  DummyChatRepository? chats,
  GroupsRepository? groups,
  FakeCallsRepository? calls,
  List<FakeCallMedia>? rooms,
  FakeCallAlerts? alerts,
  List<FakeFaceCheck>? faceChecks,
  Stream<List<ConnectivityResult>>? network,
  FakeRealtimeSource? realtime,
  FakeMessageNotifications? notifications,
  FakePushService? push,
  AttachmentRepository? attachments,
  JsonVault? favourites,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  FlutterSecureStorage.setMockInitialValues({});
  final repository = auth ?? FakeAuthRepository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(repository),
        apiClientProvider.overrideWithValue(api ?? _okApi()),
        // Never the phone's own: its plugin doesn't answer in tests.
        addressBookProvider.overrideWithValue(
          addressBook ?? _FakeAddressBook(const []),
        ),
        chatRepositoryProvider.overrideWithValue(
          chats ?? DummyChatRepository(DummyChatSource()),
        ),
        if (groups != null) groupsRepositoryProvider.overrideWithValue(groups),
        if (attachments != null)
          attachmentRepositoryProvider.overrideWithValue(attachments),
        e2eeRepositoryProvider.overrideWithValue(e2ee ?? FakeE2eeRepository()),
        favouritesStoreProvider.overrideWithValue(
          FavouritesStore(favourites ?? MemoryVault()),
        ),
        if (push == null)
          pushHandlerProvider.overrideWith((ref) {})
        else
          pushNotificationServiceProvider.overrideWithValue(push),
        networkChangesProvider.overrideWithValue(
          () => network ?? const Stream.empty(),
        ),
        realtimeSourceProvider.overrideWithValue(
          realtime ?? FakeRealtimeSource(),
        ),
        messageNotificationsProvider.overrideWithValue(
          notifications ?? FakeMessageNotifications(),
        ),
        callAlertsProvider.overrideWithValue(alerts ?? FakeCallAlerts()),
        ringbackProvider.overrideWithValue(FakeRingback()),
        if (calls != null) callsRepositoryProvider.overrideWithValue(calls),
        callMediaFactoryProvider.overrideWithValue(() {
          final room = FakeCallMedia();
          rooms?.add(room);
          return room;
        }),
        faceCheckFactoryProvider.overrideWithValue(({
          required actions,
          required onPhoto,
          required onFailed,
        }) {
          final check = FakeFaceCheck(
            actions: actions,
            onPhoto: onPhoto,
            onFailed: onFailed,
          );
          faceChecks?.add(check);
          return check;
        }),
        ...overrides,
      ],
      child: const ChatApp(),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

Future<void> _sendCodeTo(WidgetTester tester, String mobileNumber) async {
  await tester.enterText(find.byType(TextFormField), mobileNumber);
  await tester.tap(find.text('Send code'));
  await tester.pumpAndSettle();
}

Future<void> _enterCode(WidgetTester tester, String code) async {
  await tester.enterText(find.byType(TextField), code);
  await tester.pumpAndSettle();
}

Future<void> _createPin(WidgetTester tester, String pin) async {
  expect(find.text('Create your PIN'), findsOneWidget);
  await _enterCode(tester, pin);
  expect(find.text('Confirm your PIN'), findsOneWidget);
  await _enterCode(tester, pin);
}

/// Verifies the number by SMS.
Future<void> _signIn(WidgetTester tester) async {
  await _sendCodeTo(tester, '771234567');
  await _enterCode(tester, FakeAuthRepository.validCode);
}

/// The chat list's title: a chat can be called ChatWBee too.
final _homeTitle = find.descendant(
  of: find.byType(HomeScreen),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Text &&
        widget.data == 'ChatWBee' &&
        widget.style?.fontSize == 28,
  ),
);

/// In Settings, further down.
Future<void> _tapLogOut(WidgetTester tester) async {
  final logOut = find.text('Log out');
  await tester.scrollUntilVisible(
    logOut,
    200,
    scrollable: find
        .descendant(
          of: find.byType(SettingsScreen),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.ensureVisible(logOut);
  await tester.pumpAndSettle();
  await tester.tap(logOut);
  await tester.pumpAndSettle();
}

/// From the chats: the last item of the three-dot menu.
Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.more_vert_rounded));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Settings'));
  await tester.pumpAndSettle();
}

/// Verifies the number by SMS, enters the one-time PIN, then chooses a PIN.
Future<void> _login(WidgetTester tester) async {
  await _signIn(tester);
  expect(find.text('Enter your one-time PIN'), findsOneWidget);
  await _enterCode(tester, FakeAuthRepository.oneTimePin);
  await _createPin(tester, '4821');
}

/// Switches to another app and back after [away]. Flutter draws no frames
/// while the app is hidden, so the screens change on the way back.
Future<void> _leaveAndComeBack(
  WidgetTester tester, {
  Duration away = Duration.zero,
}) async {
  for (final state in [
    AppLifecycleState.resumed,
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  if (away > Duration.zero) await tester.pump(away);
  for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pumpAndSettle();
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ChatApp)));

/// Taps one of the chips above the chat list, which may have to be scrolled
/// to: the tests' font is wider than the phone's.
Future<void> _showChats(WidgetTester tester, ChatFilter filter) async {
  final chip = find.byKey(ValueKey('chat-filter-${filter.name}'));
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

/// A phone with no room left.
/// Answers each favourite change after the seconds given for it, in turn,
/// with an error if it fails.
class _SlowFavourites extends DummyChatRepository {
  _SlowFavourites(this.answers) : super(DummyChatSource());

  final List<(int, bool)> answers;
  var _asked = 0;

  @override
  Future<void> setFavourite(String chatId, bool favourite) async {
    final (seconds, fails) = answers[_asked++];
    await Future<void>.delayed(Duration(seconds: seconds));
    if (fails) throw const ApiException('No connection.');
    await super.setFavourite(chatId, favourite);
  }
}

/// [chats], answering each star change after the milliseconds given for
/// it, in turn; those in [fails] with an error.
class _SlowMarks extends DummyChatRepository {
  _SlowMarks(
    DummyChatRepository chats,
    this.ms, {
    this.late = false,
    this.fails = const {},
  }) : _chats = chats,
       super(DummyChatSource());

  final DummyChatRepository _chats;
  final List<int> ms;
  final Set<int> fails;

  /// Takes the change only as it answers.
  final bool late;
  var _asked = 0;

  /// Whether one of [fails] has answered.
  var failed = false;

  /// How long reading the marks takes, from when they're read.
  Duration? readDelay;

  @override
  int get marksRead => _chats.marksRead;

  @override
  Future<List<Chat>> fetchChats() => _chats.fetchChats();

  @override
  Future<MessagePage> fetchMessages(String chatId, {int? before}) =>
      _chats.fetchMessages(chatId, before: before);

  @override
  Future<MessageMarks> fetchMarks(String chatId) async {
    final marks = await _chats.fetchMarks(chatId);
    final delay = readDelay;
    if (delay != null) await Future<void>.delayed(delay);
    return marks;
  }

  /// Taken in the order asked, as the server does, but answered late.
  @override
  Future<void> setStarred(String chatId, String messageId, bool on) async {
    final ask = _asked++;
    final wait = Duration(milliseconds: ms[ask]);
    if (fails.contains(ask)) {
      await Future<void>.delayed(wait);
      failed = true;
      throw const ApiException('No connection.');
    }
    if (!late) await _chats.setStarred(chatId, messageId, on);
    await Future<void>.delayed(wait);
    if (late) await _chats.setStarred(chatId, messageId, on);
  }
}

/// [chats], whose starred messages can't be read the first time.
class _FlakyStarred extends DummyChatRepository {
  _FlakyStarred(this._chats) : super(DummyChatSource());

  final DummyChatRepository _chats;
  var _failed = false;

  @override
  Future<List<Chat>> fetchChats() => _chats.fetchChats();

  @override
  Future<Message?> fetchMessage(String chatId, String messageId) =>
      _chats.fetchMessage(chatId, messageId);

  @override
  Future<List<StarredMessage>> fetchStarred() async {
    if (!_failed) {
      _failed = true;
      throw const ApiException('No connection.');
    }
    return _chats.fetchStarred();
  }
}

/// Hidden chats can't be fetched.
class _NoHiddenChats extends DummyChatRepository {
  _NoHiddenChats() : super(DummyChatSource());

  @override
  Future<List<Chat>> fetchHiddenChats() async =>
      throw const ApiException('No connection.');
}

/// A server that answers with nothing after a wrong PIN, and only once
/// [slow] completes.
class _SlowServer extends DummyChatRepository {
  _SlowServer(this.auth) : super(DummyChatSource());

  final FakeAuthRepository auth;
  Completer<void>? slow;

  /// What's asked for now, by the PIN entered before it.
  Future<T> answer<T>(T all, T nothing) async {
    final empty = auth.emptyMode;
    await slow?.future;
    return empty ? nothing : all;
  }

  @override
  Future<List<Chat>> fetchChats() async =>
      answer(await super.fetchChats(), const []);
}

class _SlowCalls extends FakeCallsRepository {
  _SlowCalls(this.server);

  final _SlowServer server;

  @override
  Future<CallHistoryPage> history({int limit = 30, int? before}) =>
      server.answer(
        CallHistoryPage([
          CallLogEntry(
            callId: 'call-7',
            chatId: 'c4',
            time: DateTime.now(),
            others: const [User(id: '4', name: 'Ruwan Jayasinghe')],
          ),
        ]),
        const CallHistoryPage([]),
      );
}

/// Hands each "typing" update to [said].
class _TypingChats extends DummyChatRepository {
  _TypingChats(this.said) : super(DummyChatSource());

  final void Function(String chatId, bool typing) said;

  @override
  Future<void> setTyping(String chatId, bool typing) async =>
      said(chatId, typing);
}

/// Stands in for downloading and decrypting a file: [open] hands back
/// a path without touching disk.
/// Kasun's chat (c2) in two pages of 30: "cricket" is in the newer page
/// once and in the older page once.
class _PagedChats extends DummyChatRepository {
  _PagedChats() : super(DummyChatSource());

  /// The `before` of each page asked for.
  final pages = <int?>[];

  static final _all = [
    for (var i = 0; i < 60; i++)
      Message(
        id: 'p$i',
        text: switch (i) {
          3 => 'Cricket match eka kawadada?',
          50 => 'Aluth cricket bat ekak gaththa',
          _ => 'Message $i',
        },
        time: DateTime(2026, 12, 1).add(Duration(minutes: i)),
        isMe: i.isEven,
        cursor: i,
      ),
  ];

  @override
  Future<MessagePage> fetchMessages(String chatId, {int? before}) async {
    if (chatId != 'c2') return super.fetchMessages(chatId, before: before);
    pages.add(before);
    return before == null
        ? MessagePage(_all.sublist(30), hasMore: true, nextCursor: 30)
        : MessagePage(_all.sublist(0, 30));
  }
}

/// [_PagedChats] with replies written on ChatWBee Web, which only say which
/// message they quote: one on the same page, one on an older page, and one
/// that is gone.
class _WebReplies extends _PagedChats {
  /// The messages asked for one at a time.
  final asked = <String>[];
  var offline = false;
  Message? old = _old;

  static final _old = Message(
    id: 'old',
    text: '*Old* plan',
    time: DateTime(2026, 11, 30),
    isMe: false,
    senderId: '2',
    cursor: -1,
  );

  static Message _said(int i, String text, {String? quoting}) => Message(
    id: 'w$i',
    text: text,
    time: DateTime(2026, 12, 2).add(Duration(minutes: i)),
    isMe: false,
    senderId: '2',
    cursor: 100 + i,
    replyTo: quoting == null ? null : ReplyTo(messageId: quoting),
  );

  @override
  Future<MessagePage> fetchMessages(String chatId, {int? before}) async {
    final page = await super.fetchMessages(chatId, before: before);
    if (chatId != 'c2' || before != null) return page;
    return MessagePage(
      [
        ...page.messages,
        _said(1, 'New plan'),
        _said(2, 'To the new one', quoting: 'w1'),
        _said(3, 'To the old one', quoting: 'old'),
        _said(4, 'Still to the old one', quoting: 'old'),
        _said(5, 'To a lost one', quoting: 'gone'),
      ],
      hasMore: true,
      nextCursor: 30,
    );
  }

  @override
  Future<Message?> fetchMessage(String chatId, String messageId) async {
    asked.add(messageId);
    if (offline) throw const ApiException("Can't reach ChatWBee.");
    return messageId == 'old' ? old : null;
  }
}

/// The microphone: records nothing, says how loud on request.
/// Uploads fail for files named in [failing].
class _FailingUploads extends DummyChatRepository {
  _FailingUploads(super.source, {required this.failing});

  final Set<String> failing;

  @override
  Future<MessageAttachment> upload(
    String chatId,
    MessageAttachment attachment,
  ) async {
    if (failing.contains(attachment.fileName)) {
      throw const ApiException('Upload failed');
    }
    return super.upload(chatId, attachment);
  }
}

class _FakeRecorder implements VoiceRecorder {
  final log = <String>[];
  final _levels = StreamController<double>.broadcast();

  void level(double level) => _levels.add(level);

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<void> start() async => log.add('start');

  @override
  Stream<double> levels() => _levels.stream;

  @override
  Future<void> pause() async => log.add('pause');

  @override
  Future<void> resume() async => log.add('resume');

  @override
  Future<String?> stop() async {
    log.add('stop');
    return '/voice.m4a';
  }

  @override
  Future<void> cancel() async => log.add('cancel');

  @override
  Future<void> dispose() async {}
}

/// The message box alone, recording with [recorder]: what it sends.
Future<List<VoiceNote>> _pumpInput(
  WidgetTester tester,
  _FakeRecorder recorder,
) async {
  FlutterSecureStorage.setMockInitialValues({});
  final sent = <VoiceNote>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        voiceRecorderProvider.overrideWithValue(() => recorder),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const Spacer(),
              MessageInput(onSend: (_, _, _, _) {}, onVoice: sent.add),
            ],
          ),
        ),
      ),
    ),
  );
  return sent;
}

/// Records the secure window, and says when the screen is recorded.
class _FakeScreenSecurity extends ScreenSecurity {
  final secured = <bool>[];
  final recording = StreamController<bool>.broadcast();

  @override
  Future<void> secure(bool on) async => secured.add(on);

  @override
  Stream<bool> captured() => recording.stream;
}

class _FakeAttachments extends AttachmentRepository {
  _FakeAttachments() : super(ApiClient());

  final opened = <String>[];

  /// The files kept to send, by name.
  final kept = <String>[];

  @override
  Future<String> keep(
    String messageId,
    String fileName,
    Uint8List bytes,
  ) async {
    kept.add(fileName);
    return '/attachments/$messageId/$fileName';
  }

  @override
  Future<File?> existing(String messageId) async => null;

  @override
  Future<File> open(String messageId, MessageAttachment attachment) async {
    opened.add(messageId);
    return File('/attachments/$messageId/${attachment.fileName}');
  }

  /// Every file is a real one-pixel PNG.
  @override
  Future<Uint8List> read(String messageId, MessageAttachment attachment) async {
    opened.add(messageId);
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
  }
}

/// Other apps' shares, without the phone: what the test shares.
class _FakeSharedInbox extends SharedInbox {
  _FakeSharedInbox([this._waiting])
    : super(const MethodChannel('test/shared_in'));

  SharedInBatch? _waiting;
  final _came = StreamController<void>.broadcast();

  /// Let go of, sent or not.
  final discarded = <SharedInBatch>[];

  /// Shares [batch] while the app runs, as the phone says so.
  void arrive(SharedInBatch batch) {
    _waiting = batch;
    _came.add(null);
  }

  @override
  Stream<void> get arrivals => _came.stream;

  @override
  Future<SharedInBatch?> take() async {
    final batch = _waiting;
    _waiting = null;
    return batch;
  }

  /// Photos are real one-pixel PNGs; other files, their path's bytes.
  @override
  Future<SharedPick> pick(SharedInFile file) async {
    final mime = file.mime ?? mimeTypeOf(file.name);
    final kind = attachmentKindOf(mime);
    final bytes = kind == AttachmentKind.image
        ? base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
          )
        : Uint8List.fromList(utf8.encode(file.path));
    return (
      picked: PickedAttachment(
        name: file.name,
        kind: kind,
        size: bytes.length,
        bytes: bytes,
        width: kind == AttachmentKind.image ? 1 : null,
        height: kind == AttachmentKind.image ? 1 : null,
      ),
      mime: mime,
    );
  }

  @override
  Future<void> discard(SharedInBatch batch) async => discarded.add(batch);
}

/// The phone's share sheet, without the phone: what was shared.
class _FakeSharer extends Sharer {
  final shared = <String>[];

  /// Where each would point from, on an iPad.
  final origins = <Rect?>[];

  @override
  Future<void> shareFile(String path, {String? mime, Rect? origin}) async {
    shared.add('$path ($mime)');
    origins.add(origin);
  }

  /// Several at once: "file (mime) + file (mime) + text".
  @override
  Future<void> shareAll(
    List<SharedFile> files, {
    String? text,
    Rect? origin,
  }) async {
    shared.add(
      [
        for (final file in files) '${file.path} (${file.mime})',
        ?text,
      ].join(' + '),
    );
    origins.add(origin);
  }

  @override
  Future<void> shareText(String text, {Rect? origin}) async {
    shared.add(text);
    origins.add(origin);
  }
}

/// Face verification without a camera: the test says when a face is in
/// the circle and when each challenge is done.
class FakeFaceCheck extends FaceCheck {
  FakeFaceCheck({
    required this.actions,
    required this.onPhoto,
    required this.onFailed,
  });

  final List<LivenessAction> actions;
  final void Function(Uint8List photo) onPhoto;
  final void Function(String reason) onFailed;
  var restarts = 0;

  @override
  bool started = false;

  @override
  String? error;

  @override
  DetectionStatus status = DetectionStatus.initializing;

  @override
  final completedActions = <LivenessAction>[];

  @override
  LivenessAction? get currentAction => completedActions.length < actions.length
      ? actions[completedActions.length]
      : null;

  @override
  Widget preview() => const ColoredBox(color: Colors.black);

  @override
  Future<void> start() async {
    started = true;
    status = DetectionStatus.noFace;
    notifyListeners();
  }

  @override
  Future<void> restart() async {
    restarts++;
    completedActions.clear();
    status = DetectionStatus.noFace;
    notifyListeners();
  }

  /// A face is in the circle: the challenges start.
  void faceIn() {
    status = DetectionStatus.actionInProgress;
    notifyListeners();
  }

  /// The current challenge is done; after the last one, [photo] is taken.
  void pass(Uint8List photo) {
    completedActions.add(currentAction!);
    if (currentAction == null) {
      status = DetectionStatus.completed;
      notifyListeners();
      onPhoto(photo);
    } else {
      notifyListeners();
    }
  }

  void fail(String reason) {
    status = DetectionStatus.failed;
    notifyListeners();
    onFailed(reason);
  }
}

/// A 1×1 PNG.
const _tinyPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

/// The parts of Firebase Auth the server's own SMS codes must not touch.
class _NoFirebase implements fb.FirebaseAuth {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Firebase was used: ${invocation.memberName}');
}

void main() {
  testWidgets('login texts a code to the number and signs in with it', (
    tester,
  ) async {
    final auth = await _pumpApp(tester);
    expect(find.text('Welcome back 👋'), findsOneWidget);
    expect(find.byType(AppLogo), findsOneWidget);
    expect(find.text('Full name'), findsNothing);

    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter your mobile number'), findsOneWidget);

    await _sendCodeTo(tester, '077 123 4567');
    expect(auth.codeSentTo, '+94771234567');
    expect(find.text('Enter the code'), findsOneWidget);
    expect(
      find.text('We sent a 6-digit code to\n+94771234567'),
      findsOneWidget,
    );
    expect(find.text('Resend code in 0:30'), findsOneWidget);

    await _enterCode(tester, '000000');
    expect(
      find.text('That code is incorrect. Please try again.'),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      isEmpty,
    );
    expect(_homeTitle, findsNothing);

    await _enterCode(tester, FakeAuthRepository.validCode);
    expect(find.text('Enter the code'), findsNothing);
    expect(auth.signUp, isNull);

    // A new phone: the one-time PIN an admin texted, then its own PIN.
    expect(find.text('Enter your one-time PIN'), findsOneWidget);
    await _enterCode(tester, '1111');
    expect(find.text('That PIN is incorrect. 4 tries left.'), findsOneWidget);
    await _enterCode(tester, FakeAuthRepository.oneTimePin);

    await _createPin(tester, '4821');
    expect(auth.pin, '4821');
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets("the server's own SMS codes wait a minute before a resend", (
    tester,
  ) async {
    final auth = await _pumpApp(tester);
    auth.method = OtpMethod.sms;
    await _sendCodeTo(tester, '771234567');
    expect(find.text('Resend code in 1:00'), findsOneWidget);
    await _enterCode(tester, FakeAuthRepository.validCode);
    expect(find.text('Enter your one-time PIN'), findsOneWidget);
  });

  testWidgets('too many codes requested: the number waits for the countdown, '
      'another one does not', (tester) async {
    final auth = await _pumpApp(tester);
    const why = 'Please wait before requesting another code.';
    auth.codeError = AuthException(
      why,
      retryAt: clock.now().add(const Duration(seconds: 75)),
    );
    ElevatedButton button() =>
        tester.widget<ElevatedButton>(find.byType(ElevatedButton));
    Future<void> type(String number) async {
      await tester.enterText(find.byType(TextFormField), number);
      await tester.pump();
    }

    await type('771234567');
    await tester.tap(find.text('Send code'));
    await tester.pump();
    expect(find.text(why), findsOneWidget);
    expect(find.text('Send code in 1:15'), findsOneWidget);
    expect(button().onPressed, isNull);
    // Nor from the keyboard.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(auth.codeRequests, 1);

    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Send code in 0:45'), findsOneWidget);

    // The number was wrong: the right one needn't wait.
    await type('771234568');
    expect(find.text(why), findsNothing);
    expect(find.text('Send code'), findsOneWidget);
    expect(button().onPressed, isNotNull);
    await type('0771234567');
    expect(find.text('Send code in 0:45'), findsOneWidget);

    // Over.
    await tester.pump(const Duration(seconds: 45));
    expect(find.text(why), findsNothing);
    auth.codeError = null;
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Enter the code'), findsOneWidget);
  });

  testWidgets('too many codes requested on a resend: it counts down again', (
    tester,
  ) async {
    final auth = await _pumpApp(tester);
    await _sendCodeTo(tester, '771234567');
    await tester.pump(const Duration(seconds: 31));
    const why = 'Too many codes for this number.';
    auth.codeError = AuthException(
      why,
      retryAt: clock.now().add(const Duration(minutes: 20)),
    );
    await tester.tap(find.text('Resend code'));
    await tester.pump();
    expect(find.text(why), findsOneWidget);
    expect(find.text('Resend code in 20:00'), findsOneWidget);
    expect(find.text('Resend code'), findsNothing);

    // Back at the number, it's the same wait.
    await tester.tap(find.text('Change number').last);
    await tester.pump();
    expect(find.text(why), findsOneWidget);
    expect(find.text('Send code in 20:00'), findsOneWidget);
    await tester.pump(const Duration(minutes: 20));
    expect(find.text('Send code'), findsOneWidget);
    expect(find.text(why), findsNothing);
  });

  testWidgets('creating a PIN asks for it twice and refuses easy PINs', (
    tester,
  ) async {
    final auth = await _pumpApp(tester);
    await _signIn(tester);
    await _enterCode(tester, FakeAuthRepository.oneTimePin);

    for (final easy in ['1111', '1234', '4321']) {
      await _enterCode(tester, easy);
      expect(
        find.textContaining('That PIN is too easy to guess.'),
        findsOneWidget,
      );
      expect(find.text('Create your PIN'), findsOneWidget);
    }

    await _enterCode(tester, '4821');
    await _enterCode(tester, '4822');
    expect(find.text('PINs do not match. Please try again.'), findsOneWidget);
    expect(find.text('Create your PIN'), findsOneWidget);
    expect(auth.pin, isNull);

    await _createPin(tester, '4821');
    expect(auth.pin, '4821');
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets('opening the app again unlocks with the PIN', (tester) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository.signedIn(pin: '4821'),
    );
    expect(find.text('Welcome back 👋'), findsOneWidget);
    expect(find.text('Enter your 4-digit PIN to log in'), findsOneWidget);
    expect(find.text('Demo User · +94771234567'), findsOneWidget);
    expect(find.text('Mobile number'), findsNothing);

    await _enterCode(tester, '4821');
    expect(_homeTitle, findsOneWidget);
    expect(auth.emptyMode, isFalse);
  });

  testWidgets('a wrong PIN is never called wrong', (tester) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository.signedIn(pin: '4821'),
    );
    await _enterCode(tester, '0000');
    // The server opens an empty app instead of saying the PIN was wrong.
    expect(find.textContaining('ncorrect'), findsNothing);
    expect(find.textContaining('wrong'), findsNothing);
    expect(_homeTitle, findsOneWidget);
    expect(auth.emptyMode, isTrue);
  });

  testWidgets('after a wrong PIN nothing from before shows, even while the '
      'internet is slow or gone', (tester) async {
    final auth = FakeAuthRepository.signedIn(pin: '4821');
    final server = _SlowServer(auth);
    final calls = _SlowCalls(server);
    await _pumpApp(tester, auth: auth, chats: server, calls: calls);
    await _enterCode(tester, '4821');
    expect(find.text('Kasun Silva'), findsWidgets);
    await tester.tap(find.text('Calls'));
    await tester.pumpAndSettle();
    expect(find.text('Ruwan Jayasinghe'), findsOneWidget);

    /// Neither tab has anyone on it.
    Future<void> expectNobody() async {
      for (final tab in ['Calls', 'Chats']) {
        await tester.tap(find.text(tab));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        for (final user in DummyChatSource.users) {
          expect(find.text(user.name), findsNothing, reason: '$tab: $user');
        }
      }
    }

    // Asked for with the right PIN, answered after the wrong one.
    final late = server.slow = Completer<void>();
    unawaited(_container(tester).read(chatsProvider.notifier).refresh());
    unawaited(_container(tester).read(callHistoryProvider.notifier).refresh());
    await tester.pump();

    await _leaveAndComeBack(tester);
    final slow = server.slow = Completer<void>();
    await tester.enterText(find.byType(TextField), '0000');
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(auth.emptyMode, isTrue);
    expect(_homeTitle, findsOneWidget);
    await expectNobody();
    late.complete();
    await tester.pump(const Duration(milliseconds: 500));
    await expectNobody();

    // It never answers.
    slow.completeError(const ApiException("Can't reach ChatWBee."));
    await tester.pump(const Duration(milliseconds: 500));
    await expectNobody();

    // The right PIN brings everything back.
    server.slow = null;
    await _leaveAndComeBack(tester);
    await _enterCode(tester, '4821');
    expect(find.text('Kasun Silva'), findsWidgets);
    await tester.tap(find.text('Calls'));
    await tester.pumpAndSettle();
    expect(find.text('Ruwan Jayasinghe'), findsOneWidget);
  });

  testWidgets('too many wrong PINs show the blocked screen', (tester) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository.signedIn(pin: '4821'),
    );
    auth.blockNextUnlock = true;
    await _enterCode(tester, '0000');
    expect(find.text('Temporarily blocked'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining(RegExp(r'^1[45]:\d\d$')), findsOneWidget);
    expect(auth.isSignedIn, isTrue);
  });

  testWidgets('forgot PIN moves on once an admin has reset it', (tester) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository.signedIn(pin: '4821'),
    );
    await tester.tap(find.text('Forgot PIN?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('I have a one-time PIN'));
    await tester.pumpAndSettle();
    expect(find.textContaining("hasn't been reset yet"), findsOneWidget);
    expect(find.text('Enter your 4-digit PIN to log in'), findsOneWidget);

    auth.serverPinStatus = PinStatus.oneTimePinRequired;
    await tester.tap(find.text('Forgot PIN?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('I have a one-time PIN'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your one-time PIN'), findsOneWidget);
    expect(auth.isSignedIn, isTrue);
  });

  testWidgets('online every minute while the app is open, offline before '
      'it locks', (tester) async {
    late FakeAuthRepository auth;
    final said = <String>[];
    final api = ApiClient(
      httpClient: MockClient((request) async {
        if (request.method == 'PUT' && request.url.path.endsWith('/status')) {
          final online = jsonDecode(request.body)['isOnline'] as bool;
          // A locked device can't say it went offline.
          said.add(online ? 'online' : 'offline, ${auth.locks} locks');
        }
        return http.Response(jsonEncode({'success': true}), 200);
      }),
    );
    final network = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(network.close);
    auth = await _pumpApp(tester, api: api, network: network.stream);
    await _signIn(tester);
    await _enterCode(tester, FakeAuthRepository.oneTimePin);
    expect(said, isEmpty); // Not before the app is unlocked.
    await _createPin(tester, '4821');
    expect(said, ['online']);

    // The server counts a phone online for 3 minutes after it last heard.
    await tester.pump(const Duration(seconds: 59));
    expect(said, ['online']);
    await tester.pump(const Duration(seconds: 1));
    expect(said, ['online', 'online']);
    await tester.pump(const Duration(seconds: 60));
    expect(said, hasLength(3));

    // The network drops and comes back: online straight away.
    network.add([ConnectivityResult.none]);
    await tester.pump();
    expect(said, hasLength(3));
    network.add([ConnectivityResult.wifi]);
    await tester.pump();
    expect(said, hasLength(4));
    network.add([ConnectivityResult.wifi, ConnectivityResult.mobile]);
    await tester.pump();
    expect(said, hasLength(4));

    // To the background: offline, then locked; nothing while away.
    said.clear();
    await _leaveAndComeBack(tester, away: const Duration(minutes: 5));
    expect(said, ['offline, 0 locks']);
    expect(auth.locks, 1);

    // Online again once unlocked.
    expect(find.text('Enter your 4-digit PIN to log in'), findsOneWidget);
    await _enterCode(tester, '4821');
    expect(said, ['offline, 0 locks', 'online']);

    // Logged out: no more beats.
    final container = ProviderScope.containerOf(tester.element(_homeTitle));
    await _openSettings(tester);
    await _tapLogOut(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Log out'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back 👋'), findsOneWidget);
    await tester.pump(const Duration(minutes: 3));
    expect(said, ['offline, 0 locks', 'online']);
    expect(container.read(presenceHeartbeatProvider).isRunning, isFalse);
  });

  testWidgets('offline behind the photo picker, which keeps the app open', (
    tester,
  ) async {
    final said = <bool>[];
    final api = ApiClient(
      httpClient: MockClient((request) async {
        if (request.method == 'PUT' && request.url.path.endsWith('/status')) {
          said.add(jsonDecode(request.body)['isOnline'] as bool);
        }
        return http.Response(jsonEncode({'success': true}), 200);
      }),
    );
    final auth = await _pumpApp(tester, api: api);
    await _login(tester);
    final notifier = ProviderScope.containerOf(
      tester.element(_homeTitle),
    ).read(authProvider.notifier);

    final picking = Completer<void>();
    final picked = notifier.keepUnlockedWhile(() => picking.future);
    await _leaveAndComeBack(tester, away: const Duration(minutes: 2));
    picking.complete();
    await picked;
    expect(auth.locks, 0);
    expect(said, [true, false, true]);
    await tester.pump(const Duration(seconds: 1)); // the chats, again
  });

  testWidgets('typing stops when the message is sent, the chat is left '
      'or the app goes away, before it locks', (tester) async {
    late FakeAuthRepository auth;
    final said = <String>[];
    final chats = _TypingChats(
      (chatId, typing) => said.add('$chatId $typing, ${auth.locks} locks'),
    );
    auth = await _pumpApp(tester, chats: chats);
    await _login(tester);
    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
    }

    await tester.tap(find.text('Kasun Silva'));
    await tester.pumpAndSettle();
    await type('Hi');
    await type('Hi there');
    expect(said, ['c2 true, 0 locks']);
    await tester.pumpAndSettle(); // the send button comes in
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    expect(said, ['c2 true, 0 locks', 'c2 false, 0 locks']);

    said.clear();
    await type('See you');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(said, ['c2 true, 0 locks', 'c2 false, 0 locks']);

    said.clear();
    await tester.tap(find.text('Kasun Silva'));
    await tester.pumpAndSettle();
    await type('Bye');
    await _leaveAndComeBack(tester, away: const Duration(minutes: 1));
    expect(said, ['c2 true, 0 locks', 'c2 false, 0 locks']);
    expect(auth.locks, 1);
  });

  testWidgets('coming back from a file in another app keeps the app open', (
    tester,
  ) async {
    final auth = await _pumpApp(tester);
    await _login(tester);
    final notifier = ProviderScope.containerOf(
      tester.element(_homeTitle),
    ).read(authProvider.notifier);

    // A PDF opens in another app; the user reads it and comes back.
    await notifier.keepUnlockedWhileAway(() async => true);
    await _leaveAndComeBack(tester, away: const Duration(minutes: 3));
    expect(auth.locks, 0);
    expect(_homeTitle, findsOneWidget);

    // Only that one trip: leaving again locks as usual.
    await _leaveAndComeBack(tester);
    expect(auth.locks, 1);
    expect(find.text('Enter your 4-digit PIN to log in'), findsOneWidget);
    await _enterCode(tester, '4821');

    // Away too long: the PIN again.
    await notifier.keepUnlockedWhileAway(() async => true);
    await _leaveAndComeBack(
      tester,
      away: AuthNotifier.awayLimit + const Duration(minutes: 1),
    );
    expect(auth.locks, 2);
    expect(find.text('Enter your 4-digit PIN to log in'), findsOneWidget);
  });

  testWidgets('a video shows its frame and length, and plays in the app', (
    tester,
  ) async {
    final files = _FakeAttachments();
    final video = Message(
      id: 'v1',
      text: '',
      time: DateTime(2026, 12, 4, 10),
      isMe: false,
      senderName: 'Kasun Silva',
      attachment: MessageAttachment(
        kind: AttachmentKind.video,
        id: 'a1',
        url: '/uploads/a1',
        key: 'key',
        digest: 'digest',
        fileName: 'clip.mp4',
        mime: 'video/mp4',
        size: 3 * 1024 * 1024,
        durationSeconds: 75,
        width: 1280,
        height: 720,
        thumbnail: _tinyPng,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [attachmentRepositoryProvider.overrideWithValue(files)],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: AttachmentView(
                message: video,
                textColor: Colors.black,
                metaColor: Colors.grey,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Before it's downloaded: the thumbnail from the message, its length,
    // and a download button with its size.
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('1:15'), findsOneWidget);
    expect(find.text('3.0 MB'), findsOneWidget);
    expect(find.byIcon(Icons.download_rounded), findsOneWidget);
    expect(
      tester.getSize(find.byType(AspectRatio)).aspectRatio,
      closeTo(16 / 9, 0.01),
    );

    await tester.tap(find.byType(AttachmentView));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(files.opened, ['v1']);
    // Played here, not in another app (which would ask for the PIN on
    // the way back).
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    expect(find.text('Kasun Silva'), findsOneWidget);

    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.text('3.0 MB'), findsNothing);
  });

  testWidgets('a voice note shows the sender, a waveform and its length', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: VoiceNoteView(
              file: Future.value(File('voice.m4a')),
              attachment: const MessageAttachment(
                kind: AttachmentKind.voice,
                durationSeconds: 7,
                waveform: [10, 60, 100, 40],
              ),
              messageId: 'm1',
              isMe: false,
              author: const User(id: '94771234567', name: 'Kasun Silva'),
              color: Colors.black,
              metaColor: Colors.grey,
              onRetry: () {},
              footer: const Text('10:30'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(Avatar), findsOneWidget);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.byKey(const ValueKey('voice-waveform')), findsOneWidget);
    expect(find.text('0:07'), findsOneWidget);
    expect(find.text('10:30'), findsOneWidget);
  });

  group('voice messages, as on WhatsApp', () {
    final mic = find.byKey(const ValueKey('mic-button'));

    testWidgets('hold the mic to record, let go to send', (tester) async {
      final recorder = _FakeRecorder();
      final sent = await _pumpInput(tester, recorder);
      final finger = await tester.startGesture(tester.getCenter(mic));
      await tester.pump();
      await tester.pump();
      expect(find.text('Slide to cancel'), findsOneWidget);
      expect(find.byKey(const ValueKey('record-lock')), findsOneWidget);

      recorder.level(0.5);
      await tester.pump(const Duration(milliseconds: 2100));
      expect(find.text('0:02'), findsOneWidget);
      await finger.up();
      await tester.pump();

      expect(recorder.log, ['start', 'stop']);
      expect(sent.single.seconds, 2);
      expect(sent.single.levels, [0.5]);
      expect(find.text('Slide to cancel'), findsNothing);
    });

    testWidgets('slide left to cancel', (tester) async {
      final recorder = _FakeRecorder();
      final sent = await _pumpInput(tester, recorder);
      final finger = await tester.startGesture(tester.getCenter(mic));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await finger.moveBy(const Offset(-70, 0));
      await tester.pump();
      expect(find.text('Slide to cancel'), findsOneWidget);
      await finger.moveBy(const Offset(-70, 0));
      await tester.pump();
      expect(find.text('Slide to cancel'), findsNothing);
      await finger.up();
      await tester.pump();

      expect(recorder.log, ['start', 'cancel']);
      expect(sent, isEmpty);
    });

    testWidgets('slide up to lock, then pause, resume and send', (
      tester,
    ) async {
      final recorder = _FakeRecorder();
      final sent = await _pumpInput(tester, recorder);
      final finger = await tester.startGesture(tester.getCenter(mic));
      await tester.pump();
      await tester.pump();
      await finger.moveBy(const Offset(0, -50));
      await tester.pump();
      await finger.moveBy(const Offset(0, -60));
      await tester.pump();
      await finger.up();
      await tester.pump();

      // Still recording without the finger.
      expect(find.byKey(const ValueKey('recording-locked')), findsOneWidget);
      expect(sent, isEmpty);
      await tester.pump(const Duration(milliseconds: 3050));
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      expect(find.byTooltip('Resume'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('0:03'), findsOneWidget); // paused time doesn't count
      await tester.tap(find.byTooltip('Resume'));
      await tester.pump();
      await tester.tap(find.byTooltip('Send voice message'));
      await tester.pump();

      expect(recorder.log, ['start', 'pause', 'resume', 'stop']);
      expect(sent.single.seconds, 3);
      expect(sent.single.viewOnce, isFalse);
      expect(find.byKey(const ValueKey('recording-locked')), findsNothing);
    });

    testWidgets('locked, it can be sent view once; the next one is not', (
      tester,
    ) async {
      final recorder = _FakeRecorder();
      final sent = await _pumpInput(tester, recorder);
      Future<void> lockAndRecord() async {
        final finger = await tester.startGesture(tester.getCenter(mic));
        await tester.pump();
        await tester.pump();
        await finger.moveBy(const Offset(0, -50));
        await tester.pump();
        await finger.moveBy(const Offset(0, -60));
        await tester.pump();
        await finger.up();
        await tester.pump(const Duration(milliseconds: 1500));
      }

      final toggle = find.byKey(const ValueKey('view-once-toggle'));
      await lockAndRecord();
      expect(find.byTooltip('View once'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pump();
      expect(find.byTooltip('View once: on'), findsOneWidget);
      await tester.tap(find.byTooltip('Send voice message'));
      await tester.pump();
      expect(sent.single.viewOnce, isTrue);

      await lockAndRecord();
      expect(find.byTooltip('View once'), findsOneWidget);
      await tester.tap(find.byTooltip('Send voice message'));
      await tester.pump();
      expect([for (final note in sent) note.viewOnce], [true, false]);
    });

    testWidgets('a tap on the mic says to hold it', (tester) async {
      final recorder = _FakeRecorder();
      final sent = await _pumpInput(tester, recorder);
      await tester.tap(mic);
      await tester.pump();
      await tester.pump();
      expect(find.text('Hold to record, release to send.'), findsOneWidget);
      expect(sent, isEmpty);
      expect(recorder.log, isNot(contains('stop')));
    });
  });

  testWidgets('a link being typed shows its preview, which goes with the '
      'message unless closed', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final sent = <(String, MessageLink?)>[];
    final asked = <String>[];
    final previews = PagePreviews(
      client: MockClient((request) async {
        asked.add('${request.url}');
        return http.Response(
          '<html><head>'
          '<meta property="og:title" content="Ballys menu">'
          '<meta property="og:description" content="Food">'
          '</head></html>',
          200,
          headers: {'content-type': 'text/html'},
        );
      }),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
          pagePreviewsProvider.overrideWithValue(previews),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const Spacer(),
                MessageInput(
                  onSend: (text, _, link, _) => sent.add((text, link)),
                  onVoice: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    Future<void> typeAndWait(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      // Not while still typing.
      expect(find.byKey(const ValueKey('composer-link-preview')), findsNothing);
      await tester.pump(const Duration(milliseconds: 800));
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }
    }

    await typeAndWait('Menu https://ballys.lk/menu');
    expect(find.text('Ballys menu'), findsOneWidget);
    // The page once, and its icon: here a page too, so none.
    expect(asked, ['https://ballys.lk/menu', 'https://ballys.lk/favicon.ico']);
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    expect(sent.single.$1, 'Menu https://ballys.lk/menu');
    expect(sent.single.$2?.title, 'Ballys menu');
    await tester.pump();
    expect(find.text('Ballys menu'), findsNothing); // gone with the text

    // Closed: the message goes without it.
    await typeAndWait('Again https://ballys.lk/menu');
    await tester.tap(find.byTooltip('Remove preview'));
    await tester.pump();
    expect(find.text('Ballys menu'), findsNothing);
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    expect(sent.last.$1, 'Again https://ballys.lk/menu');
    expect(sent.last.$2, isNull);
  });

  testWidgets("a long message goes with its link's small picture, or none, "
      'to fit', (tester) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Nimali Perera').last);
    await tester.pumpAndSettle();
    final screen = tester.widget<ChatScreen>(find.byType(ChatScreen));
    final conversation = ProviderScope.containerOf(
      tester.element(find.byType(ChatScreen)),
    ).read(conversationProvider(screen.chatId).notifier);
    // A message is at most 172,000 bytes, with room to spare.
    Future<Uint8List?> sent(int sharp, int small) async {
      final sending = conversation.send(
        'https://ballys.lk',
        link: MessageLink(
          url: 'https://ballys.lk',
          title: 'Ballys',
          image: Uint8List(sharp),
          smallImage: Uint8List(small),
        ),
      );
      // The fake server's reply takes a moment.
      await tester.pump(const Duration(seconds: 1));
      await sending;
      await tester.pumpAndSettle();
      return chats.given.last.link!.image;
    }

    expect((await sent(60000, 20000))!.length, 60000);
    expect((await sent(150000, 20000))!.length, 20000);
    expect(await sent(150000, 130000), isNull);
  });

  testWidgets('a text can be sent view once: without a link preview, and '
      'only that one; not while editing', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final previews = PagePreviews(
      client: MockClient(
        (_) async => http.Response(
          '<html><head><title>Ballys menu</title></head></html>',
          200,
          headers: {'content-type': 'text/html'},
        ),
      ),
    );
    final sent = <(String, MessageLink?, bool)>[];
    final editing = ValueNotifier<String?>(null);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
          pagePreviewsProvider.overrideWithValue(previews),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const Spacer(),
                ValueListenableBuilder(
                  valueListenable: editing,
                  builder: (_, text, _) => MessageInput(
                    onSend: (text, _, link, once) =>
                        sent.add((text, link, once)),
                    onVoice: (_) {},
                    editingText: text,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final toggle = find.byKey(const ValueKey('view-once-toggle'));
    final notice = find.byKey(const ValueKey('view-once-notice'));
    final preview = find.byKey(const ValueKey('composer-link-preview'));
    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(); // the mic turns into send
      await tester.pump(const Duration(milliseconds: 800));
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }
    }

    // Nothing typed: the mic, and no switch.
    expect(toggle, findsNothing);
    await type('Our secret https://ballys.lk/menu');
    expect(preview, findsOneWidget);
    expect(notice, findsNothing);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.byTooltip('View once: on'), findsOneWidget);
    expect(notice, findsOneWidget);
    expect(preview, findsNothing);
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    expect(sent.single, ('Our secret https://ballys.lk/menu', null, true));

    // The next one is not.
    await type('And this');
    expect(find.byTooltip('View once'), findsOneWidget);
    expect(notice, findsNothing);
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    expect(sent.last, ('And this', null, false));

    // Turned on, then the text goes: it stays on for what's typed next.
    await type('Wait');
    await tester.tap(toggle);
    await tester.pump();
    await type('');
    expect(toggle, findsNothing);
    expect(notice, findsNothing);
    await type('Now');
    expect(find.byTooltip('View once: on'), findsOneWidget);

    // Editing: a message is changed, never made view once.
    editing.value = 'Hello';
    await tester.pump();
    expect(toggle, findsNothing);
    expect(notice, findsNothing);
    await type('Hello there');
    await tester.tap(find.byIcon(Icons.check_rounded));
    await tester.pump();
    expect(sent.last, ('Hello there', null, false));
  });

  testWidgets('a message too long to send says so and stays in the box', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final sent = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const Spacer(),
                MessageInput(
                  onSend: (text, _, _, _) => sent.add(text),
                  onVoice: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // 3 bytes a letter: one over the limit.
    final tooLong = 'අ' * (Message.maxTextBytes ~/ 3 + 1);
    await tester.enterText(find.byType(TextField), tooLong);
    // The mic turns into send.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    expect(sent, isEmpty);
    expect(
      find.text('This message is too long. Send it in parts.'),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      tooLong,
    );

    await tester.enterText(find.byType(TextField), 'Hi');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    expect(sent, ['Hi']);
  });

  testWidgets('the attach menu offers document, camera, gallery and audio', (
    tester,
  ) async {
    AttachFrom? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async => picked = await showAttachSheet(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    for (final label in ['Document', 'Camera', 'Gallery', 'Audio']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('attach-gallery')));
    await tester.pumpAndSettle();
    expect(picked, AttachFrom.gallery);
    expect(find.text('Gallery'), findsNothing);
  });

  testWidgets('going to the background locks the app and closes screens', (
    tester,
  ) async {
    final auth = await _pumpApp(tester);
    await _login(tester);
    await _openSettings(tester);
    expect(find.text('Theme'), findsOneWidget);

    await _leaveAndComeBack(tester);
    expect(auth.locks, 1);
    expect(find.text('Enter your 4-digit PIN to log in'), findsOneWidget);
    expect(find.text('Theme'), findsNothing);

    await _enterCode(tester, '4821');
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets('change number goes back to the number step', (tester) async {
    await _pumpApp(tester);
    await _sendCodeTo(tester, '771234567');
    expect(find.text('Enter the code'), findsOneWidget);

    await tester.tap(find.text('Change number'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back 👋'), findsOneWidget);
    expect(find.text('771234567'), findsOneWidget);
  });

  testWidgets('logging in with a number that never signed up offers sign-up', (
    tester,
  ) async {
    final auth = await _pumpApp(tester)
      ..hasAccount = false;
    await _signIn(tester);

    // Back at the number, which can be fixed or signed up with.
    expect(find.text('No account found'), findsOneWidget);
    expect(find.textContaining('+94771234567'), findsOneWidget);
    expect(auth.isSignedIn, isFalse);
    await tester.tap(find.text('Change number'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back 👋'), findsOneWidget);
    expect(find.text('771234567'), findsOneWidget);

    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    await _enterCode(tester, FakeAuthRepository.validCode);
    await tester.tap(find.byKey(const ValueKey('offer-sign-up')));
    await tester.pumpAndSettle();
    expect(find.text('Join ChatWBee'), findsOneWidget);
    expect(find.text('771234567'), findsOneWidget);
    expect(find.text('Start face verification'), findsOneWidget);
  });

  testWidgets('signing in again after a logout goes straight to a new PIN', (
    tester,
  ) async {
    // The server reuses the device that logged out: no one-time PIN.
    final auth = await _pumpApp(tester)
      ..serverPinStatus = PinStatus.createPin;
    await _signIn(tester);
    expect(find.text('Enter your one-time PIN'), findsNothing);
    await _createPin(tester, '4821');
    expect(auth.pin, '4821');
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets("the account's community shows on the PIN screen, not the "
      'chat list', (tester) async {
    final auth = await _pumpApp(tester)
      ..community = const Community(
        id: 1,
        name: 'Colombo',
        displayName: 'Colombo Club',
      );
    await _login(tester);
    expect(_homeTitle, findsOneWidget);
    expect(find.text('Colombo Club'), findsNothing);

    // Every time the app opens.
    await _leaveAndComeBack(tester);
    expect(
      find.text('Enter your $pinLength-digit PIN to log in'),
      findsOneWidget,
    );
    expect(find.text('Colombo Club'), findsOneWidget);
    expect(find.byIcon(Icons.groups_rounded), findsOneWidget); // no logo yet
    expect(auth.isSignedIn, isTrue);
  });

  testWidgets('signup asks for a selfie, name and mobile number only', (
    tester,
  ) async {
    final auth = await _pumpApp(tester);
    // A small phone: the form scrolls.
    tester.view.physicalSize = const Size(1080, 1500);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Sign up'));
    await tester.tap(find.text('Sign up'));
    await tester.pumpAndSettle();

    expect(find.text('Join ChatWBee'), findsOneWidget);
    expect(find.byType(AppLogo), findsNothing);
    // Plainly needed, and how it goes.
    expect(find.text('Face verification'), findsOneWidget);
    expect(find.text('Required'), findsOneWidget);
    for (final step in ['1. Fit your face', '2. Blink', '3. Turn left']) {
      expect(find.text(step), findsOneWidget);
    }
    expect(find.text('Start face verification'), findsOneWidget);
    expect(find.text('Full name'), findsOneWidget);
    expect(find.text('Mobile number'), findsNWidgets(2));
    expect(find.text('Membership number'), findsNothing);
    expect(find.text('PIN'), findsNothing);

    final face = find.text('Face verification');
    await tester.ensureVisible(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(face).dy, lessThan(0));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    // All that's missing at once, and back up to the face.
    expect(find.text('Please enter your name'), findsOneWidget);
    expect(find.text('Please enter your mobile number'), findsOneWidget);
    expect(find.text('Please verify your face to continue.'), findsOneWidget);
    expect(tester.getTopLeft(face).dy, greaterThanOrEqualTo(0));

    await tester.enterText(find.byType(TextFormField).at(0), 'Member Test');
    await tester.enterText(find.byType(TextFormField).at(1), '771234567');
    await tester.ensureVisible(find.text('Send code'));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Please verify your face to continue.'), findsOneWidget);
    expect(auth.codeSentTo, isNull);
  });

  testWidgets('face verification asks for a blink, then a turn left, and '
      'the photo is reviewed before sign-up uses it', (tester) async {
    final checks = <FakeFaceCheck>[];
    final auth = await _pumpApp(tester, faceChecks: checks);
    await tester.tap(find.text('Sign up'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start face verification'));
    await tester.pumpAndSettle();

    final check = checks.single;
    expect(check.actions, [LivenessAction.blink, LivenessAction.turnLeft]);
    expect(find.text('Face Verification'), findsOneWidget);
    expect(find.text('Fit your face in the circle'), findsOneWidget);
    expect(find.text('Blink'), findsOneWidget);
    expect(find.text('Turn left'), findsOneWidget);

    check.faceIn();
    await tester.pump();
    expect(find.text('Blink your eyes'), findsOneWidget);
    expect(find.text('Step 1 of 2'), findsOneWidget);

    final first = base64Decode(_tinyPng);
    check.pass(first);
    await tester.pumpAndSettle();
    expect(find.text('Slowly turn your head left'), findsOneWidget);
    expect(find.text('Step 2 of 2'), findsOneWidget);

    check.pass(first);
    await tester.pumpAndSettle();
    expect(find.text('Photo captured!'), findsOneWidget);
    // The review opens by itself, and again from the button once closed.
    expect(find.text('Liveness verified'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Liveness verified'), findsNothing);

    // Not good enough: take it again.
    await tester.tap(find.text('Review photo'));
    await tester.pumpAndSettle();
    expect(find.text('Liveness verified'), findsOneWidget);
    await tester.tap(find.text('Retake'));
    await tester.pumpAndSettle();
    expect(check.restarts, 1);
    expect(find.text('Fit your face in the circle'), findsOneWidget);

    // A failed try can be tried again too.
    check.fail('Session timed out');
    await tester.pumpAndSettle();
    expect(find.text('Verification failed'), findsOneWidget);
    expect(find.textContaining('Session timed out. Use good light'), findsOne);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(check.restarts, 2);

    final second = Uint8List.fromList([...first]);
    check
      ..faceIn()
      ..pass(second)
      ..pass(second);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply photo'));
    await tester.pumpAndSettle();

    // Back on sign-up, with the photo.
    expect(find.text('Join ChatWBee'), findsOneWidget);
    expect(find.text('Face verified'), findsOneWidget);
    expect(find.text('Required'), findsNothing);
    expect(find.text('Verify again'), findsOneWidget);

    // Tapped, it shows large.
    bool large(Widget widget) =>
        widget is Image &&
        widget.image is MemoryImage &&
        identical((widget.image as MemoryImage).bytes, second);
    expect(find.byWidgetPredicate(large), findsNothing);
    await tester.tap(find.byIcon(Icons.zoom_in_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Your photo'), findsOneWidget);
    expect(find.byWidgetPredicate(large), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate(large), findsNothing);
    await tester.enterText(find.byType(TextFormField).at(0), 'Member Test');
    await tester.enterText(find.byType(TextFormField).at(1), '771234567');
    await tester.ensureVisible(find.text('Send code'));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    await _enterCode(tester, FakeAuthRepository.validCode);
    expect(auth.signUp?.photoBytes, same(second));
  });

  testWidgets('a photo taken while the tips are open is reviewed once they '
      'close', (tester) async {
    final checks = <FakeFaceCheck>[];
    await _pumpApp(tester, faceChecks: checks);
    await tester.tap(find.text('Sign up'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start face verification'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('How it works'));
    await tester.pumpAndSettle();
    final photo = base64Decode(_tinyPng);
    checks.single
      ..faceIn()
      ..pass(photo)
      ..pass(photo);
    await tester.pumpAndSettle();
    expect(find.text('Liveness verified'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Liveness verified'), findsOneWidget);
  });

  testWidgets('cancelling face verification leaves sign-up without a photo', (
    tester,
  ) async {
    await _pumpApp(tester);
    await tester.tap(find.text('Sign up'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start face verification'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Join ChatWBee'), findsOneWidget);
    expect(find.text('Start face verification'), findsOneWidget);
  });

  testWidgets('a pending account waits for approval, then the PIN', (
    tester,
  ) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository(status: AccountStatus.pending),
    );
    await _signIn(tester);
    expect(find.text('Waiting for approval'), findsOneWidget);
    expect(find.text('+94771234567'), findsOneWidget);
    expect(_homeTitle, findsNothing);

    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for approval'), findsOneWidget);

    auth.status = AccountStatus.approved;
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your one-time PIN'), findsOneWidget);
    await _enterCode(tester, FakeAuthRepository.oneTimePin);
    await _createPin(tester, '4821');
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets('a pending account can log out', (tester) async {
    await _pumpApp(
      tester,
      auth: FakeAuthRepository(status: AccountStatus.pending),
    );
    await _signIn(tester);
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back 👋'), findsOneWidget);
  });

  testWidgets('a second phone shows a QR code until the primary links it', (
    tester,
  ) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository(role: DeviceRole.pending),
    );
    await _signIn(tester);
    expect(find.text('Link this phone'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('Code expires in 9:59'), findsOneWidget);

    auth.approveLink();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    // Linking replaces the one-time PIN.
    await _createPin(tester, '4821');
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets('a declined link offers a new QR code', (tester) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository(role: DeviceRole.pending),
    );
    await _signIn(tester);
    auth.linkStatus = LinkStatus.rejected;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Linking was declined.'), findsOneWidget);

    auth.linkStatus = LinkStatus.pending;
    await tester.tap(find.text('Show a new code'));
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
  });

  testWidgets('a second phone can start over without the primary', (
    tester,
  ) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository(role: DeviceRole.pending),
    );
    await _signIn(tester);
    await tester.tap(find.text("Can't use your primary phone?"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Start over'));
    await tester.pumpAndSettle();

    expect(find.text('Enter your one-time PIN'), findsOneWidget);
    await _enterCode(tester, FakeAuthRepository.oneTimePin);
    await _createPin(tester, '4821');

    expect(find.text('Start over on this phone'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Start over'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Start over').last);
    await tester.pumpAndSettle();
    expect(auth.startedOver, isTrue);
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets('a new primary writes down its recovery code first', (
    tester,
  ) async {
    final e2ee = FakeE2eeRepository(next: const E2eeNeedsRecoverySetup());
    await _pumpApp(tester, e2ee: e2ee);
    await _login(tester);
    expect(find.text('Write down your recovery code'), findsOneWidget);

    final groups = [
      for (final text in tester.widgetList<Text>(
        find.byWidgetPredicate(
          (w) => w is Text && RegExp(r'^[0-9A-Z]{5}$').hasMatch(w.data ?? ''),
        ),
      ))
        text.data!,
    ];
    expect(groups, hasLength(6));
    await tester.tap(find.text("I've written it down"));
    await tester.pumpAndSettle();
    expect(e2ee.setUpWith, groups.join());
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets('a primary that lost its history asks for the recovery code', (
    tester,
  ) async {
    final e2ee = FakeE2eeRepository(next: const E2eeNeedsRecoveryCode());
    await _pumpApp(tester, e2ee: e2ee);
    await _login(tester);
    expect(find.text('Enter your recovery code'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'AAAAA-AAAAA');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
      find.text("That recovery code isn't right. 4 tries left."),
      findsOneWidget,
    );

    await tester.enterText(
      find.byType(TextField),
      FakeE2eeRepository.recoveryCode,
    );
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(e2ee.restoredWith, FakeE2eeRepository.recoveryCode);
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets('too many wrong codes count down until it can be tried again', (
    tester,
  ) async {
    final e2ee = FakeE2eeRepository(next: const E2eeNeedsRecoveryCode());
    await _pumpApp(tester, e2ee: e2ee);
    await _login(tester);
    e2ee.restoreError = E2eeException(
      'Too many tries. Try again in 2 minutes.',
      code: 'recovery_temporarily_blocked',
      retryAt: clock.now().add(const Duration(minutes: 2)),
    );
    await tester.enterText(find.byType(TextField), 'AAAAA-AAAAA');
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(find.text('Too many tries. Try again in 2:00.'), findsOneWidget);
    FilledButton button() => tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Continue'),
    );
    expect(button().onPressed, isNull);

    await tester.pump(const Duration(seconds: 61));
    expect(find.text('Too many tries. Try again in 0:59.'), findsOneWidget);

    e2ee.restoreError = null;
    await tester.pump(const Duration(seconds: 60));
    expect(find.textContaining('Too many tries'), findsNothing);
    expect(button().onPressed, isNotNull);
  });

  testWidgets('without the code, a primary starts history over', (
    tester,
  ) async {
    final e2ee = FakeE2eeRepository(next: const E2eeNeedsRecoveryCode());
    await _pumpApp(tester, e2ee: e2ee);
    await _login(tester);

    await tester.tap(find.text("I don't have my recovery code"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Start over'));
    await tester.pumpAndSettle();
    expect(find.text('Write down your recovery code'), findsOneWidget);
  });

  testWidgets('a second phone can restore with the recovery code', (
    tester,
  ) async {
    final auth = FakeAuthRepository(role: DeviceRole.pending);
    final e2ee = FakeE2eeRepository(auth: auth);
    await _pumpApp(tester, auth: auth, e2ee: e2ee);
    await _signIn(tester);
    await tester.tap(find.text("Can't use your primary phone?"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use recovery code'));
    await tester.pumpAndSettle();

    expect(find.text('Enter your one-time PIN'), findsOneWidget);
    await _enterCode(tester, FakeAuthRepository.oneTimePin);
    await _createPin(tester, '4821');

    expect(find.text('Enter your recovery code'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      FakeE2eeRepository.recoveryCode,
    );
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(e2ee.restoredWith, FakeE2eeRepository.recoveryCode);
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets('a logged-out device stays listed until the primary removes '
      'it', (tester) async {
    final devices = <Map<String, Object?>>[
      {
        'deviceId': 'phone',
        'platform': 'android',
        'deviceName': 'Pixel 8',
        'role': 'primary',
        'isCurrent': true,
      },
      {
        'deviceId': 'ipad',
        'platform': 'ios',
        'deviceName': 'iPad',
        'role': 'linked',
      },
      {
        'deviceId': 'old',
        'platform': 'android',
        'deviceName': 'Old phone',
        'role': 'linked',
        'signedOut': true,
        'signedOutAt': DateTime.now()
            .subtract(const Duration(hours: 2))
            .toIso8601String(),
      },
    ];
    final deleted = <String>[];
    final api = ApiClient(
      httpClient: MockClient((request) async {
        final path = request.url.pathSegments;
        if (request.method == 'GET' && path.last == 'devices') {
          return http.Response(
            jsonEncode({'success': true, 'devices': devices}),
            200,
          );
        }
        if (request.method == 'DELETE' && path[path.length - 2] == 'devices') {
          // The first DELETE logs it out, a second takes it off the list.
          final id = path.last;
          deleted.add(id);
          final device = devices.firstWhere((d) => d['deviceId'] == id);
          if (device['signedOut'] == true) {
            devices.remove(device);
          } else {
            device
              ..['signedOut'] = true
              ..['signedOutAt'] = DateTime.now().toIso8601String();
          }
        }
        return http.Response(jsonEncode({'success': true}), 200);
      }),
    );
    await _pumpApp(tester, api: api);
    await _login(tester);
    await _openSettings(tester);
    await tester.tap(find.text('Linked devices'));
    await tester.pumpAndSettle();

    Finder tile(String name) => find.widgetWithText(Card, name);
    final loggedOut = find.text('Logged out');
    expect(loggedOut, findsOneWidget);
    expect(
      tester.getTopLeft(tile('iPad')).dy,
      lessThan(tester.getTopLeft(loggedOut).dy),
    );
    expect(
      tester.getTopLeft(tile('Old phone')).dy,
      greaterThan(tester.getTopLeft(loggedOut).dy),
    );

    // Log out the iPad: it moves down with the old phone.
    await tester.tap(
      find.descendant(of: tile('iPad'), matching: find.byTooltip('Log out')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Log out'));
    await tester.pumpAndSettle();
    expect(deleted, ['ipad']);
    expect(find.byTooltip('Log out'), findsNothing);
    expect(
      tester.getTopLeft(tile('iPad')).dy,
      greaterThan(tester.getTopLeft(loggedOut).dy),
    );

    // Remove the old phone from the list.
    await tester.tap(
      find.descendant(
        of: tile('Old phone'),
        matching: find.byTooltip('Remove'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Remove Old phone?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(deleted, ['ipad', 'old']);
    expect(find.text('Old phone'), findsNothing);
    expect(find.text('iPad'), findsOneWidget);
  });

  testWidgets('contacts on ChatWBee open a new chat', (tester) async {
    final api = ApiClient(
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/users/contacts/match')) {
          final sent = (jsonDecode(request.body) as Map)['phoneNumbers'];
          expect(sent, containsAll(['077 123 4568', '+44 7700 900123']));
          return http.Response(
            jsonEncode({
              'success': true,
              'users': [
                {
                  'userId': '+94771234568',
                  'name': 'Nimal P',
                  'about': 'Busy',
                  'matchedNumbers': ['077 123 4568'],
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      }),
    );
    final addressBook = _FakeAddressBook([
      (name: 'Nimal', numbers: ['077 123 4568']),
      (name: 'Sam', numbers: ['+44 7700 900123']),
    ], allowed: false);
    await _pumpApp(tester, api: api, addressBook: addressBook);
    await _login(tester);

    await tester.tap(find.byIcon(Icons.people_outline_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Find your friends'), findsOneWidget);

    addressBook.allowed = true;
    await tester.tap(find.text('Allow access'));
    await tester.pumpAndSettle();
    expect(find.text('Nimal'), findsOneWidget); // the address book's name
    expect(find.text('Busy'), findsOneWidget);
    expect(find.text('Sam'), findsNothing); // not on ChatWBee

    await tester.tap(find.text('Nimal'));
    await tester.pumpAndSettle();
    expect(find.textContaining('end-to-end encrypted'), findsWidgets);
    expect(find.text('Nimal'), findsOneWidget);
  });

  group('someone not in the contacts, by phone number '
      '(MOBILE_INTEGRATION §6)', () {
    late List<Map<String, dynamic>> lookups;
    late bool down;

    /// Only Nimal is a contact; Ruwan is on ChatWBee too.
    ApiClient api() => ApiClient(
      httpClient: MockClient((request) async {
        var users = <Map<String, dynamic>>[];
        if (request.url.path.endsWith('/users/contacts/match')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['lookupOnly'] == true) {
            lookups.add(body);
            if (down) throw http.ClientException('No route to host');
            if ((body['phoneNumbers'] as List).single.endsWith('712223334')) {
              users = [
                {'userId': '+94712223334', 'name': 'Ruwan', 'about': 'Hi'},
              ];
            }
          } else {
            users = [
              {
                'userId': '+94771234568',
                'name': 'Nimal P',
                'matchedNumbers': ['077 123 4568'],
              },
            ];
          }
        }
        return http.Response(
          jsonEncode({'success': true, 'users': users}),
          200,
        );
      }),
    );

    setUp(() {
      lookups = [];
      down = false;
    });

    Future<void> open(
      WidgetTester tester, {
      bool allowed = true,
      bool newChat = false,
    }) async {
      await _pumpApp(
        tester,
        api: api(),
        addressBook: _FakeAddressBook([
          (name: 'Nimal', numbers: ['077 123 4568']),
        ], allowed: allowed),
      );
      await _login(tester);
      await tester.tap(
        newChat
            ? find.byTooltip('New chat')
            : find.byIcon(Icons.people_outline_rounded),
      );
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
    }

    const stopped = Duration(milliseconds: 500);

    testWidgets('it is looked up once typed, without saving it as a contact, '
        'and a message can be sent', (tester) async {
      await open(tester);
      await type(tester, '071 222 333');
      await tester.pump(const Duration(milliseconds: 300));
      await type(tester, '071 222 3334');
      expect(find.text('Nimal'), findsNothing);
      expect(find.text('Looking for this number…'), findsOneWidget);
      await tester.pump(stopped);
      await tester.pumpAndSettle();
      expect(lookups, [
        {
          'phoneNumbers': ['0712223334'],
          'lookupOnly': true,
        },
      ]);
      expect(find.text('Ruwan'), findsOneWidget);
      expect(find.text('+94 71 222 3334'), findsOneWidget);

      await tester.tap(find.text('Ruwan'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.text('Ruwan'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Hello Ruwan');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Hello Ruwan'), findsOneWidget);
    });

    testWidgets("New chat does too, also when contacts can't be read, and "
        'back is the chats', (tester) async {
      await open(tester, allowed: false, newChat: true);
      expect(find.text('Find your friends'), findsOneWidget);
      expect(find.text('New group'), findsOneWidget);
      await type(tester, '+94 (71) 222-3334');
      expect(find.text('New group'), findsNothing);
      await tester.pump(stopped);
      await tester.pumpAndSettle();
      expect(lookups.single['phoneNumbers'], ['+94712223334']);
      await tester.tap(find.text('Ruwan'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_homeTitle, findsOneWidget);
    });

    testWidgets("a contact's number, however it is written, finds the "
        'contact without asking the server', (tester) async {
      await open(tester);
      for (final written in [
        '0',
        '+',
        '077 123',
        '0771234568',
        '+94 77 123 4568',
        '0094771234568',
        'nim',
      ]) {
        await type(tester, written);
        await tester.pump(stopped);
        expect(find.text('Nimal'), findsOneWidget, reason: written);
      }
      // Neither a contact nor a whole number.
      for (final written in ['Ruwan', '071 222', '+947 122']) {
        await type(tester, written);
        await tester.pump(stopped);
        expect(find.text('Nimal'), findsNothing, reason: written);
        expect(find.textContaining('No contacts found'), findsOneWidget);
      }
      expect(lookups, isEmpty);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(find.text('Nimal'), findsOneWidget);
    });

    testWidgets('says when nobody has it, when it is their own, and when it '
        "couldn't be checked", (tester) async {
      await open(tester);
      await type(tester, '0779999999');
      await tester.pump(stopped);
      await tester.pumpAndSettle();
      expect(find.textContaining("isn't on ChatWBee"), findsOneWidget);

      await type(tester, '0771234567');
      await tester.pump(stopped);
      expect(find.text('This is your own number.'), findsOneWidget);
      expect(lookups, hasLength(1));

      down = true;
      await type(tester, '0712223334');
      await tester.pump(stopped);
      await tester.pumpAndSettle();
      expect(find.textContaining("Couldn't check"), findsOneWidget);
      expect(lookups, hasLength(2));
      down = false;
      await tester.tap(find.textContaining("Couldn't check"));
      await tester.pump(stopped);
      await tester.pumpAndSettle();
      expect(find.text('Ruwan'), findsOneWidget);
      // Answered again: the chats are read again too.
      await tester.pump(const Duration(milliseconds: 400));
    });
  });

  testWidgets('once the chats show, the address book goes to the server '
      'without asking, as only contacts see statuses', (tester) async {
    final matched = <Object?>[];
    final api = ApiClient(
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/users/contacts/match')) {
          matched.add((jsonDecode(request.body) as Map)['phoneNumbers']);
          return http.Response(jsonEncode({'success': true, 'users': []}), 200);
        }
        return http.Response(jsonEncode({'success': true}), 200);
      }),
    );
    final addressBook = _FakeAddressBook([
      (name: 'Nimal', numbers: ['077 123 4568']),
    ]);
    await _pumpApp(tester, api: api, addressBook: addressBook);
    await _login(tester);
    await tester.pumpAndSettle();
    expect(matched, [
      ['077 123 4568'],
    ]);
    expect(addressBook.asked, 0);
  });

  test('easy PINs are refused before they reach the server', () {
    expect(pinProblem('4821'), isNull);
    expect(pinProblem('1357'), isNull);
    for (final easy in ['0000', '1111', '1234', '6789', '4321', '3210']) {
      expect(pinProblem(easy), isNotNull, reason: easy);
    }
    expect(pinProblem('123'), isNotNull);
  });

  test('reads the API account, falling back to the number for a name', () {
    final account = Account.fromJson({
      'userId': '+94771234567',
      'name': null,
      'profileImageUrl': 'https://example.com/a.jpg',
      'accountStatus': 'rejected',
      'statusReason': 'Unknown member',
    });
    expect(account.user.id, '+94771234567');
    expect(account.user.name, '+94771234567');
    expect(account.user.initials, '#');
    expect(account.user.photoUrl, 'https://example.com/a.jpg');
    expect(account.status, AccountStatus.rejected);
    expect(account.statusReason, 'Unknown member');
    expect(account.isApproved, isFalse);

    final restored = Account.fromJson(account.toJson());
    expect(restored.status, AccountStatus.rejected);
    expect(restored.user.photoUrl, 'https://example.com/a.jpg');

    expect(
      Account.fromJson({
        'userId': '+94771234567',
        'name': 'Kasun',
      }, fallbackStatus: 'approved').isApproved,
      isTrue,
    );
    expect(AccountStatus.parse('something-new'), AccountStatus.pending);

    final device = DeviceStatus.fromJson({
      'signalDeviceId': 3,
      'role': 'pending',
      'pinStatus': 'one_time_pin_required',
      'hasKeys': false,
    });
    expect(device.signalDeviceId, 3);
    expect(device.role, DeviceRole.pending);
    expect(device.pinStatus, PinStatus.oneTimePinRequired);
    final pending = account.copyWith(device: device);
    expect(Account.fromJson(pending.toJson()).device.role, DeviceRole.pending);
    expect(PinStatus.parse('pin_required'), PinStatus.locked);
    expect(PinStatus.parse('pin_setup_required'), PinStatus.createPin);
  });

  group('ChatWBeeAuthRepository', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    test('a log-in for a number with no account signs nobody up', () async {
      final intents = <Object?>[];
      final api = ApiClient(
        httpClient: MockClient((request) async {
          final path = request.url.path.replaceFirst('/api', '');
          final body = request.body.isEmpty
              ? const <String, dynamic>{}
              : jsonDecode(request.body) as Map<String, dynamic>;
          if (path == '/auth/verify') intents.add(body['intent']);
          final (int status, Map<String, dynamic> answer) = switch (path) {
            '/auth/verify-code' => (
              200,
              {'success': true, 'firebaseIdToken': 'sms-proof'},
            ),
            '/auth/verify' when body['intent'] == 'login' => (
              404,
              {
                'success': false,
                'error': 'No account for this number',
                'code': 'account_not_found',
              },
            ),
            '/auth/verify' => (
              200,
              {
                'success': true,
                'token': 'session-token',
                'isNewUser': true,
                'accountStatus': 'pending',
                'user': {'userId': '+94771234567', 'name': 'Kasun'},
                'device': {'signalDeviceId': 1, 'role': 'primary'},
              },
            ),
            _ => (404, {'success': false, 'error': 'Not found'}),
          };
          return http.Response(
            jsonEncode(answer),
            status,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final repository = ChatWBeeAuthRepository(
        api: api,
        storage: SessionStorage(),
        firebaseAuth: _NoFirebase(),
      );
      const sent = SentCode(phoneNumber: '+94771234567', method: OtpMethod.sms);

      await expectLater(
        repository.signIn(repository.credentialFromCode(sent, '482913')),
        throwsA(
          isA<AuthException>().having(
            (e) => e.code,
            'code',
            'account_not_found',
          ),
        ),
      );
      final account = await repository.signIn(
        repository.credentialFromCode(sent, '482913'),
        signUp: const SignUpDetails(name: 'Kasun'),
      );
      expect(intents, ['login', 'signup']);
      expect(account.status, AccountStatus.pending);
      expect(account.community, isNull); // not approved into one yet
    });

    test('too many codes requested says why and when to try again', () async {
      Future<AuthException> refused(
        Map<String, dynamic> answer, {
        Map<String, String> headers = const {},
      }) async {
        final repository = ChatWBeeAuthRepository(
          api: ApiClient(
            httpClient: MockClient((request) async {
              final sms = request.url.path.endsWith('/auth/otp-method');
              return http.Response(
                jsonEncode(
                  sms
                      ? {'success': true, 'method': 'sms'}
                      : {'success': false, ...answer},
                ),
                sms ? 200 : 429,
                headers: {'content-type': 'application/json', ...headers},
              );
            }),
          ),
          storage: SessionStorage(),
          firebaseAuth: _NoFirebase(),
        );
        final failed = Completer<AuthException>();
        await repository.sendCode(
          '+94771234567',
          onCodeSent: (_) => fail('No code was sent'),
          onVerified: (_) => fail('Only Firebase verifies by itself'),
          onFailed: failed.complete,
        );
        return failed.future;
      }

      int secondsLeft(AuthException error) =>
          error.retryAt!.difference(DateTime.now()).inSeconds;

      const why = 'Please wait before requesting another code.';
      final inBody = await refused({'error': why, 'retryAfterSeconds': 45});
      expect(inBody.message, why);
      expect(secondsLeft(inBody), inInclusiveRange(43, 45));

      final inHeader = await refused(
        {'error': why},
        headers: {'retry-after': '1800'},
      );
      expect(secondsLeft(inHeader), inInclusiveRange(1798, 1800));

      final neither = await refused({});
      expect(
        neither.message,
        'Too many codes requested. Please try again later.',
      );
      expect(neither.retryAt, isNull);
    });

    test('unlocking brings the chats along, for that PIN only', () async {
      FlutterSecureStorage.setMockInitialValues({});
      var asked = 0;
      final api = ApiClient(
        httpClient: MockClient((request) async {
          final path = request.url.path.replaceFirst('/api', '');
          if (path == '/chats') asked++;
          final pin = request.body.isEmpty
              ? null
              : (jsonDecode(request.body) as Map)['pin'];
          return http.Response(
            jsonEncode({
              'success': true,
              if (path == '/auth/unlock') ...{
                'pinStatus': 'unlocked',
                'user': {'userId': '+94771234567', 'name': 'Kasun'},
                'chats': [
                  if (pin == '4821') {'chatId': 'c1'},
                ],
                'groups': <Object>[],
              },
              if (path == '/chats') 'chats': 'asked for',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final repository = ChatWBeeAuthRepository(
        api: api,
        storage: SessionStorage(),
        firebaseAuth: _NoFirebase(),
      );
      Future<Object?> chats() async => (await api.get('/chats'))['chats'];

      await repository.unlock('4821');
      expect(await chats(), [
        {'chatId': 'c1'},
      ]);
      expect(asked, 0);
      // Only once: there may be newer ones.
      expect(await chats(), 'asked for');

      // Locked before they were used: not for whoever comes next.
      await repository.unlock('4821');
      await repository.lock();
      expect(await chats(), 'asked for');

      // A wrong PIN: none.
      await repository.unlock('4821');
      await repository.unlock('0000');
      expect(await chats(), isEmpty);
      expect(asked, 2);
    });

    test("signs in with the server's own SMS code, not Firebase", () async {
      final requests = <String, Map<String, dynamic>>{};
      final api = ApiClient(
        httpClient: MockClient((request) async {
          final path = request.url.path.replaceFirst('/api', '');
          if (request.body.isNotEmpty) {
            requests[path] = jsonDecode(request.body) as Map<String, dynamic>;
          }
          Map<String, dynamic> answer = switch (path) {
            '/auth/otp-method' => {'success': true, 'method': 'sms'},
            '/auth/request-code' => {
              'success': true,
              'expiresInSeconds': 300,
              'resendAfterSeconds': 60,
            },
            '/auth/verify-code' => {
              'success': true,
              'firebaseIdToken': 'sms-proof',
            },
            '/auth/verify' => {
              'success': true,
              'token': 'session-token',
              'expiresAt': '2027-01-03T10:00:00Z',
              'isNewUser': false,
              'accountStatus': 'approved',
              'user': {
                'userId': '+94771234567',
                'name': 'Kasun',
                'location': {
                  'id': 1,
                  'name': 'Colombo',
                  'displayName': 'Colombo Club',
                  'logoUrl': 'https://cdn.test/colombo.png',
                },
              },
              'device': {
                'signalDeviceId': 2,
                'role': 'pending',
                'pinStatus': 'one_time_pin_required',
                'hasKeys': false,
              },
            },
            '/auth/unlock' => {
              'success': false,
              'error': 'Too many wrong PINs. Try again in 15 minutes.',
              'code': 'pin_temporarily_blocked',
              'retryAfterSeconds': 900,
            },
            _ => {'success': false, 'error': 'Not found'},
          };
          final status = switch (path) {
            '/auth/unlock' => 429,
            '/auth/otp-method' ||
            '/auth/request-code' ||
            '/auth/verify-code' ||
            '/auth/verify' => 200,
            _ => 404,
          };
          return http.Response(
            jsonEncode(answer),
            status,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final repository = ChatWBeeAuthRepository(
        api: api,
        storage: SessionStorage(),
        firebaseAuth: _NoFirebase(),
      );

      final sent = Completer<SentCode>();
      await repository.sendCode(
        '+94771234567',
        onCodeSent: sent.complete,
        onVerified: (_) => fail('Only Firebase verifies by itself'),
        onFailed: (e) => fail(e.message),
      );
      final code = await sent.future;
      expect(code.method, OtpMethod.sms);
      expect(code.resendAfter, const Duration(seconds: 60));
      expect(requests['/auth/request-code'], {'phoneNumber': '+94771234567'});

      final account = await repository.signIn(
        repository.credentialFromCode(code, '482913'),
      );
      expect(requests['/auth/verify-code'], {
        'phoneNumber': '+94771234567',
        'code': '482913',
      });
      expect(requests['/auth/verify']!['firebaseIdToken'], 'sms-proof');
      expect(requests['/auth/verify']!['deviceId'], isNotEmpty);
      // From the Log in screen: an unknown number isn't signed up.
      expect(requests['/auth/verify']!['intent'], 'login');
      expect(account.community?.displayName, 'Colombo Club');
      expect(account.community?.logoUrl, 'https://cdn.test/colombo.png');
      expect(account.isApproved, isTrue);
      expect(account.device.role, DeviceRole.pending);
      expect(account.device.pinStatus, PinStatus.oneTimePinRequired);
      expect(account.device.signalDeviceId, 2);

      // Too many wrong PINs: reported to the whole app, with the pause.
      final blocked = repository.authErrors.first;
      await expectLater(
        repository.unlock('0000'),
        throwsA(
          isA<ApiException>().having((e) => e.isPinBlocked, 'blocked', true),
        ),
      );
      final error = await blocked;
      expect(
        error.blockedUntil!.difference(DateTime.now()).inMinutes,
        inInclusiveRange(14, 15),
      );
    });
  });

  testWidgets('login, chat, send, logout', (tester) async {
    final e2ee = FakeE2eeRepository();
    await _pumpApp(tester, e2ee: e2ee);
    await _login(tester);
    expect(_homeTitle, findsOneWidget);
    expect(find.text('5'), findsOneWidget); // Kasun's unread badge

    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    expect(find.byType(CustomPaint), findsWidgets);

    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    expect(find.byIcon(Icons.schedule_rounded), findsOneWidget); // sending
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.schedule_rounded), findsNothing); // sent

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('5'), findsNothing); // marked as read

    await _openSettings(tester);
    expect(find.text('Demo User'), findsOneWidget);
    await _tapLogOut(tester);
    expect(find.textContaining('come back when you log in'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Log out'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back 👋'), findsOneWidget);
    expect(e2ee.wiped, isTrue); // keys and messages leave with the session
    // The primary keeps its history keyring for logging in again.
    expect(e2ee.keptKeyring, isTrue);
    expect(e2ee.forgotKeptKeyrings, isNull);
  });

  testWidgets('logging out the primary offers to sign its linked devices '
      'out too', (tester) async {
    final devices = [
      {
        'deviceId': 'this',
        'platform': 'android',
        'role': 'primary',
        'isCurrent': true,
      },
      {
        'deviceId': 'ipad',
        'platform': 'ios',
        'deviceName': 'iPad',
        'role': 'linked',
      },
      {
        'deviceId': 'old',
        'platform': 'android',
        'deviceName': 'Old phone',
        'role': 'linked',
        'signedOut': true,
      },
    ];
    final deleted = <String>[];
    final api = ApiClient(
      httpClient: MockClient((request) async {
        final path = request.url.pathSegments;
        if (request.method == 'GET' && path.last == 'devices') {
          return http.Response(
            jsonEncode({'success': true, 'devices': devices}),
            200,
          );
        }
        if (request.method == 'DELETE' && path[path.length - 2] == 'devices') {
          deleted.add(path.last);
        }
        return http.Response(jsonEncode({'success': true}), 200);
      }),
    );
    final e2ee = FakeE2eeRepository();
    await _pumpApp(tester, api: api, e2ee: e2ee);
    await _login(tester);
    await _openSettings(tester);
    await _tapLogOut(tester);

    // Only the iPad is still signed in.
    expect(find.textContaining('Sign out iPad too'), findsOneWidget);
    await tester.tap(find.text('Sign them out too'));
    await tester.pumpAndSettle();
    expect(deleted, ['ipad']);
    expect(e2ee.keptKeyring, isTrue);
    expect(find.text('Welcome back 👋'), findsOneWidget);
  });

  testWidgets('locked while a screen from Settings is open: back at the PIN, '
      'with no error', (tester) async {
    final source = FakeRealtimeSource();
    await _pumpApp(tester, api: _realtimeApi(), realtime: source);
    await _login(tester);
    await _openSettings(tester);
    await tester.tap(find.text('Blocked users'));
    await tester.pumpAndSettle();
    expect(source.signedInAs, '+94771234567');

    // Locked on the way: realtime stops while the screen covers the app.
    await _leaveAndComeBack(tester);
    expect(find.text('Enter your 4-digit PIN to log in'), findsOneWidget);
    await _enterCode(tester, '4821');
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets('"Log out and erase this phone" keeps nothing', (tester) async {
    final e2ee = FakeE2eeRepository();
    await _pumpApp(tester, e2ee: e2ee);
    await _login(tester);
    await _openSettings(tester);
    final erase = find.text('Log out and erase this phone');
    await tester.tap(find.text('Privacy'));
    await tester.pumpAndSettle();
    await tester.tap(erase);
    await tester.pumpAndSettle();

    expect(find.textContaining('Do this before you sell'), findsOneWidget);
    await tester.tap(find.text('Erase and log out'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back 👋'), findsOneWidget);
    expect(e2ee.wiped, isTrue);
    expect(e2ee.keptKeyring, isFalse);
    expect(e2ee.forgotKeptKeyrings, 'all');
  });

  testWidgets('long-press a message to react, edit, delete and reply', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    Future<void> choose(String text, String action) async {
      await tester.longPress(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    await choose('Hello', '👍');
    expect(find.text('👍'), findsOneWidget); // under the bubble

    await choose('Hello', 'Edit');
    expect(find.text('Edit message'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Hello there');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.check_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Hello there'), findsOneWidget);
    expect(find.text('edited · '), findsOneWidget);

    await choose('Hello there', 'Delete for everyone');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text(Message.deletedText), findsOneWidget);
    expect(find.text('Hello there'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Hello there'), findsOneWidget);

    await choose('Hello there', 'Reply');
    expect(find.text('Replying to You'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Again');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Replying to You'), findsNothing);
    expect(find.text('Again'), findsOneWidget);
    expect(find.text('Hello there'), findsNWidgets(2)); // and its quote
    expect(find.text('You'), findsOneWidget); // who's quoted

    // Someone else's message can't be edited or deleted for everyone.
    await tester.longPress(find.text('Machan, match eka balanna enawada?'));
    await tester.pumpAndSettle();
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Delete for everyone'), findsNothing);
    expect(find.text('Delete'), findsOneWidget);
  });

  testWidgets('a message can be deleted for everyone only as long as the '
      'server allows', (tester) async {
    final chats = DummyChatRepository(DummyChatSource())
      ..deleteForEveryoneMinutes = 35;
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Nimali Perera').last);
    await tester.pumpAndSettle();
    const older = 'Mama hondin, oyata?'; // 40 minutes ago
    const newer = 'Ow, 3.00 ta. Mama slides tika ready karannam.'; // 30
    final option = find.text('Delete for everyone');
    final asked = find.text('Delete for everyone?');
    Future<void> menu(String text) async {
      await tester.longPress(find.text(text));
      await tester.pumpAndSettle();
      expect(option, findsOneWidget);
    }

    // Too late: the option is there, but does nothing.
    await menu(older);
    expect(find.text('Only within 35 minutes'), findsOneWidget);
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(asked, findsNothing);
    expect(option, findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5)); // close the menu
    await tester.pumpAndSettle();

    // An admin shortened it meanwhile: the server refuses, the message
    // stays, and the menu knows from then on.
    chats.deleteForEveryoneMinutes = 10;
    await menu(newer);
    expect(find.textContaining('Only within'), findsNothing);
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(asked, findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(
      find.text('This message is too old to delete for everyone.'),
      findsOneWidget,
    );
    expect(find.text(newer), findsOneWidget);
    expect(find.text(Message.deletedText), findsNothing);
    await menu(newer);
    expect(find.text('Only within 10 minutes'), findsOneWidget);
  });

  testWidgets('swipe to reply, tap the quote, and see who reacted', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();

    const theirs = 'Machan, match eka balanna enawada?';
    await tester.drag(find.text(theirs), const Offset(200, 0));
    await tester.pumpAndSettle();
    expect(find.text('Replying to Kasun Silva'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Ow, enawa');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    expect(find.text(theirs), findsNWidgets(2)); // and its quote

    // The quote takes you back to the message and lights it up.
    final quote = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('quote-'),
    );
    await tester.tap(quote);
    await tester.pumpAndSettle();
    expect(find.text("The original message isn't loaded."), findsNothing);
    await tester.pump(const Duration(seconds: 2));

    // A reaction sits on the bubble; tapping it shows who reacted.
    await tester.longPress(find.text('Ow, enawa'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('❤️'));
    await tester.pumpAndSettle();
    expect(find.text('❤️'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reactions')));
    await tester.pumpAndSettle();
    expect(find.text('1 reaction'), findsOneWidget);
    expect(find.text('You'), findsWidgets);
    await tester.tap(find.text('Tap to remove'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reactions')), findsNothing);
  });

  testWidgets("a contact's changed security code shows where it happened", (
    tester,
  ) async {
    final e2ee = FakeE2eeRepository();
    await _pumpApp(tester, e2ee: e2ee, chats: _PagedChats());
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    final line = find.textContaining('Your security code with Kasun Silva');
    expect(line, findsNothing);

    DateTime at(int minute, [int second = 0]) =>
        DateTime(2026, 12, 1, 0, minute, second);
    e2ee.changedCodes.add({
      // Before the oldest message here, and between two of the last.
      '2': [DateTime(2026, 11, 1), at(57, 30)],
      'someone else': [at(58)],
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('security code'), findsOneWidget);
    double top(Finder finder) => tester.getTopLeft(finder).dy;
    expect(top(line), greaterThan(top(find.text('Message 57'))));
    expect(top(line), lessThan(top(find.text('Message 58'))));

    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(find.text('Security code changed'), findsOneWidget);
    expect(
      find.textContaining('Kasun Silva may have reinstalled'),
      findsOneWidget,
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Security code changed'), findsNothing);
  });

  testWidgets('a reply from ChatWBee Web quotes the message it answers, '
      'looked up once if it is not loaded', (tester) async {
    final chats = _WebReplies();
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    Finder quote(String id, String text) => find.descendant(
      of: find.byKey(ValueKey('quote-$id')),
      matching: find.text(text),
    );
    expect(quote('w1', 'New plan'), findsOneWidget);
    expect(quote('w1', 'Kasun Silva'), findsOneWidget);
    // As it reads, without the formatting's markers.
    expect(quote('old', 'Old plan'), findsNWidgets(2));
    expect(quote('old', 'Kasun Silva'), findsNWidgets(2));
    expect(quote('gone', "This message isn't available"), findsOneWidget);
    expect(find.text('Message'), findsNothing);
    expect(chats.asked, unorderedEquals(['old', 'gone']));

    // Not again every few seconds.
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
    expect(chats.asked, hasLength(2));
  });

  testWidgets('a looked-up quote stays with older messages, and follows '
      'what happens to its message', (tester) async {
    final chats = _WebReplies();
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    final provider = conversationProvider('c2');
    final container = _container(tester);
    final notifier = container.read(provider.notifier);
    String? quoteOf(String id) {
      final state = container.read(provider).requireValue;
      final reply = state.messages.firstWhere((m) => m.id == id);
      return state.withQuote(reply).replyTo?.preview;
    }

    unawaited(notifier.loadOlder());
    await tester.pumpAndSettle();
    expect(container.read(provider).requireValue.messages, hasLength(65));
    expect(quoteOf('w3'), 'Old plan');
    expect(chats.asked, hasLength(2));

    // Edited, then deleted, while it isn't loaded itself.
    chats.old = _WebReplies._old.copyWith(text: 'Older plan');
    unawaited(notifier.refreshMessage('old'));
    await tester.pumpAndSettle();
    expect(quoteOf('w3'), 'Older plan');
    chats.old = null;
    unawaited(notifier.refreshMessage('old'));
    await tester.pumpAndSettle();
    expect(quoteOf('w3'), "This message isn't available");

    // Deleted for me: not asked for again.
    chats.asked.clear();
    final plan = container
        .read(provider)
        .requireValue
        .messages
        .firstWhere((m) => m.id == 'w1');
    expect(quoteOf('w2'), 'New plan');
    unawaited(notifier.deleteForMe([plan]));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(quoteOf('w2'), "This message isn't available");
    expect(chats.asked, isEmpty);
  });

  testWidgets('a quote that could not be looked up offline is looked up '
      'later', (tester) async {
    final chats = _WebReplies()..offline = true;
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    expect(find.text('New plan'), findsNWidgets(2)); // that one is here
    expect(find.text('Message'), findsNWidgets(3));
    expect(find.text('Old plan'), findsNothing);

    chats.offline = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Old plan'), findsNWidgets(2));
    expect(find.text('Message'), findsNothing);
  });

  testWidgets('up among older messages, a button goes back to the newest', (
    tester,
  ) async {
    await _pumpApp(tester, chats: _PagedChats());
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    final button = find.byTooltip('Go to the newest message');
    final newest = find.text('Message 59').hitTestable();
    expect(newest, findsOneWidget);
    expect(button, findsNothing);

    // A little way up, the newest is still about there.
    final list = find.byType(ListView);
    await tester.drag(list, const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(button, findsNothing);

    // All the way up, through the older page.
    for (var i = 0; i < 12; i++) {
      await tester.drag(list, const Offset(0, 500));
      await tester.pumpAndSettle();
    }
    expect(find.text('Message 0'), findsOneWidget);
    expect(newest, findsNothing);
    // At the bottom right, above the text box.
    final at = tester.getRect(button);
    expect(at.right, greaterThan(tester.getRect(list).right - 20));
    expect(at.bottom, lessThan(tester.getRect(find.byType(MessageInput)).top));

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(newest, findsOneWidget);
    expect(button, findsNothing);

    // Scrolled down by hand, it goes too.
    await tester.drag(list, const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    await tester.drag(list, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(button, findsNothing);
  });

  testWidgets('search a chat: results marked, arrows, older pages', (
    tester,
  ) async {
    final chats = _PagedChats();
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    final box = find.byKey(const ValueKey('chat-search'));
    await tester.enterText(box, 'cricket');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    // The newest result first, marked in the text.
    expect(find.textContaining(RegExp(r'^1 of [12]$')), findsOneWidget);
    final newest = tester.widget<Text>(
      find.text('Aluth cricket bat ekak gaththa'),
    );
    final marked = <String>[];
    newest.textSpan!.visitChildren((span) {
      if (span is TextSpan && span.style?.backgroundColor != null) {
        marked.add(span.text!);
      }
      return true;
    });
    expect(marked, ['cricket']);

    // Up goes to older results, loading the older page for them.
    await tester.tap(find.byTooltip('Older result'));
    await tester.pumpAndSettle();
    expect(chats.pages, contains(30));
    expect(find.text('2 of 2'), findsOneWidget);
    expect(find.text('Cricket match eka kawadada?'), findsOneWidget);
    await tester.tap(find.byTooltip('Newer result'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2'), findsOneWidget);

    await tester.enterText(box, 'football');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('No results'), findsOneWidget);

    // Back closes the search, not the chat.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(box, findsNothing);
    expect(find.byTooltip('More'), findsOneWidget);
  });

  testWidgets('photos sent together all show at once, then go in order', (
    tester,
  ) async {
    final chats = _FailingUploads(DummyChatSource(), failing: {'2.jpg'});
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    final screen = find.byType(ChatScreen);
    final chatId = tester.widget<ChatScreen>(screen).chatId;
    final container = ProviderScope.containerOf(tester.element(screen));
    final ids = ['photo-1', 'photo-2', 'photo-3'];
    List<Message> sentTogether() => container
        .read(conversationProvider(chatId))
        .value!
        .messages
        .where((m) => ids.contains(m.id))
        .toList();
    // Sent as files, so the chat doesn't try to draw them.
    MessageAttachment photo(String name) => MessageAttachment(
      kind: AttachmentKind.file,
      fileName: name,
      mime: 'image/jpeg',
      size: 3,
      localPath: '/kept/$name',
    );

    Object? error;
    unawaited(
      container
          .read(conversationProvider(chatId).notifier)
          .sendAttachments([
            (messageId: ids[0], attachment: photo('1.jpg'), caption: 'one'),
            (messageId: ids[1], attachment: photo('2.jpg'), caption: ''),
            (messageId: ids[2], attachment: photo('3.jpg'), caption: 'three'),
          ])
          .then((_) {}, onError: (Object e) => error = e),
    );
    await tester.pump();
    expect([for (final m in sentTogether()) m.id], ids);
    expect([for (final m in sentTogether()) m.text], ['one', '', 'three']);
    expect(
      sentTogether().map((m) => m.status),
      everyElement(MessageStatus.sending),
    );

    // One after another: the first is sent while the rest wait.
    await tester.pump(const Duration(milliseconds: 300));
    expect(sentTogether().map((m) => m.status), [
      MessageStatus.sent,
      MessageStatus.failed,
      MessageStatus.sending,
    ]);
    expect(error, isNull);

    // The one that failed doesn't stop the rest; it's said at the end.
    await tester.pump(const Duration(milliseconds: 300));
    expect(sentTogether().map((m) => m.status), [
      MessageStatus.sent,
      MessageStatus.failed,
      MessageStatus.sent,
    ]);
    expect(error, isA<ApiException>());
    await tester.pumpAndSettle();
  });

  testWidgets('photos sent together share an album and go up five at a time', (
    tester,
  ) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    final screen = find.byType(ChatScreen);
    final chatId = tester.widget<ChatScreen>(screen).chatId;
    final container = ProviderScope.containerOf(tester.element(screen));
    final ids = [for (var i = 1; i <= 7; i++) 'photo-$i'];

    unawaited(
      container.read(conversationProvider(chatId).notifier).sendAttachments([
        for (final id in ids)
          (
            messageId: id,
            // Sent as files, so the chat doesn't try to draw them.
            attachment: MessageAttachment(
              kind: AttachmentKind.file,
              fileName: '$id.jpg',
              mime: 'image/jpeg',
              size: 3,
              localPath: '/kept/$id.jpg',
            ),
            caption: '',
          ),
      ]),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(chats.uploadedTogether, [5, 2]);
    final sent = container
        .read(conversationProvider(chatId))
        .value!
        .messages
        .where((m) => ids.contains(m.id))
        .toList();
    expect(sent.map((m) => m.status), everyElement(MessageStatus.sent));
    expect(sent.first.albumId, isNotNull);
    expect(sent.map((m) => m.albumId).toSet(), {sent.first.albumId});
  });

  testWidgets('photos forward from the button beside them, as one album', (
    tester,
  ) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(tester, chats: chats, attachments: _FakeAttachments());
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    final screen = find.byType(ChatScreen);
    final chatId = tester.widget<ChatScreen>(screen).chatId;
    final container = ProviderScope.containerOf(tester.element(screen));

    unawaited(
      container.read(conversationProvider(chatId).notifier).sendAttachments([
        for (final id in ['photo-1', 'photo-2'])
          (
            messageId: id,
            attachment: MessageAttachment(
              kind: AttachmentKind.image,
              fileName: '$id.jpg',
              mime: 'image/jpeg',
              size: 3,
              localPath: '/kept/$id.jpg',
            ),
            caption: '',
          ),
      ]),
    );
    await tester.pump();
    // Still being sent: nothing to forward yet.
    expect(find.byKey(const ValueKey('album-photo-1')), findsOneWidget);
    expect(find.byTooltip('Forward'), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    // One button for the album.
    expect(find.byTooltip('Forward'), findsOneWidget);
    await tester.tap(find.byTooltip('Forward'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nimali Perera'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Forwarded'), findsOneWidget);
    expect(
      [for (final m in chats.forwarded['c1']!) m.id],
      ['photo-1', 'photo-2'],
    );
    // Together there too.
    expect(chats.forwardedAlbums, hasLength(2));
    expect(chats.forwardedAlbums.first, isNotNull);
    expect(chats.forwardedAlbums.toSet(), hasLength(1));
  });

  testWidgets('a document has the forward button beside it too', (
    tester,
  ) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(tester, chats: chats, attachments: _FakeAttachments());
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    final screen = find.byType(ChatScreen);
    final chatId = tester.widget<ChatScreen>(screen).chatId;
    final container = ProviderScope.containerOf(tester.element(screen));

    unawaited(
      container
          .read(conversationProvider(chatId).notifier)
          .sendAttachment(
            messageId: 'doc-1',
            attachment: const MessageAttachment(
              kind: AttachmentKind.file,
              fileName: 'notes.pdf',
              mime: 'application/pdf',
              size: 3,
              pages: 2,
              localPath: '/kept/notes.pdf',
            ),
            caption: '',
          ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('2 pages • 3 B • PDF'), findsOneWidget);
    expect(find.byTooltip('Forward'), findsOneWidget);
    await tester.tap(find.byTooltip('Forward'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nimali Perera'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    expect([for (final m in chats.forwarded['c1']!) m.id], ['doc-1']);
  });

  testWidgets('with calling off on the server, a chat has no call buttons', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Voice call'), findsOneWidget);
    expect(find.byTooltip('Video call'), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ChatScreen)),
    );
    container.read(callingAvailableProvider.notifier).report(false);
    await tester.pump();
    expect(find.byTooltip('Voice call'), findsNothing);
    expect(find.byTooltip('Video call'), findsNothing);

    // A call that goes through (e.g. one that rings in) shows they're back.
    container.read(callingAvailableProvider.notifier).report(true);
    await tester.pump();
    expect(find.byTooltip('Voice call'), findsOneWidget);
  });

  testWidgets('a message forwards to the chats picked', (tester) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Machan, match eka balanna enawada?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forward'));
    await tester.pumpAndSettle();
    expect(find.text('Forward to…'), findsOneWidget);
    await tester.tap(find.text('Nimali Perera'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Forwarded'), findsOneWidget);
    expect(
      chats.forwarded['c1']!.single.text,
      'Machan, match eka balanna enawada?',
    );
  });

  testWidgets('a chat says when they were last seen, then that they are on', (
    tester,
  ) async {
    final seen = DateTime.now().copyWith(hour: 0, minute: 5, second: 0);
    final users = <String, Map<String, Object?>>{
      '2': {
        'userId': '2',
        'name': 'Kasun Silva',
        'isOnline': false,
        'lastSeen': seen.toUtc().toIso8601String(),
      },
    };
    await _pumpApp(tester, api: _presenceApi(users));
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    expect(find.text('last seen today at 12:05 AM'), findsOneWidget);

    final phone = find.byIcon(Icons.smartphone_rounded);
    final computer = find.byIcon(Icons.computer_rounded);
    // What's left of before isn't shown while they're away.
    users['2'] = {
      ...users['2']!,
      'onlineOn': ['mobile'],
    };
    await tester.pump(presenceEvery);
    await tester.pumpAndSettle();
    expect(phone, findsNothing);

    // On what, when the server says.
    for (final (on, onPhone, onComputer) in [
      (null, findsNothing, findsNothing),
      (['mobile'], findsOneWidget, findsNothing),
      (['web'], findsNothing, findsOneWidget),
      (['mobile', 'web'], findsOneWidget, findsOneWidget),
    ]) {
      users['2'] = {...users['2']!, 'isOnline': true, 'onlineOn': on};
      await tester.pump(presenceEvery);
      await tester.pumpAndSettle();
      expect(find.text('online'), findsOneWidget);
      expect(phone, onPhone);
      expect(computer, onComputer);
    }
  });

  testWidgets('group info shows which members are online', (tester) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(
      tester,
      chats: chats,
      groups: _FakeGroups(chats),
      api: _presenceApi({
        '1': {
          'userId': '1',
          'name': 'Nimali Perera',
          'isOnline': true,
          'onlineOn': ['web'],
        },
        '2': {'userId': '2', 'name': 'Kasun Silva', 'isOnline': false},
      }),
    );
    await _login(tester);
    await tester.tap(find.text('Team Ballys').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team Ballys').last); // the header
    await tester.pumpAndSettle();

    final nimali = find.ancestor(
      of: find.text('Nimali Perera'),
      matching: find.byType(ListTile),
    );
    final kasun = find.ancestor(
      of: find.text('Kasun Silva'),
      matching: find.byType(ListTile),
    );
    expect(
      find.descendant(of: nimali, matching: find.text('online')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: nimali,
        matching: find.byIcon(Icons.computer_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: kasun, matching: find.text('online')),
      findsNothing,
    );
  });

  testWidgets('a group admin manages members from group info', (tester) async {
    final chats = DummyChatRepository(DummyChatSource());
    final groups = _FakeGroups(chats);
    await _pumpApp(tester, chats: chats, groups: groups);
    await _login(tester);
    await tester.tap(find.text('Team Ballys').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team Ballys').last); // the header
    await tester.pumpAndSettle();
    expect(find.text('Group info'), findsOneWidget);
    expect(find.text('Group · 3 members'), findsOneWidget);
    expect(find.text('Admin'), findsOneWidget); // the user
    await tester.scrollUntilVisible(
      find.text('Delete group'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Delete group'), findsOneWidget); // they created it

    await tester.tap(find.text('Kasun Silva'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make group admin'));
    await tester.pumpAndSettle();
    expect(groups.calls, ['makeAdmin 2']);
    expect(find.text('Admin'), findsNWidgets(2));

    await tester.tap(find.text('Nimali Perera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove Nimali Perera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(groups.calls.last, 'remove 1');
    expect(find.text('Nimali Perera'), findsNothing);
    expect(find.text('Group · 2 members'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(groups.calls.last, 'adminOnly true');

    await tester.tap(find.text('Exit group'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exit'));
    await tester.pumpAndSettle();
    expect(groups.calls.last, 'leave');
    expect(_homeTitle, findsOneWidget); // back home
    expect(find.text('Team Ballys'), findsNothing);
  });

  testWidgets('renaming a group can be cancelled', (tester) async {
    final chats = DummyChatRepository(DummyChatSource());
    final groups = _FakeGroups(chats);
    await _pumpApp(tester, chats: chats, groups: groups);
    await _login(tester);
    await tester.tap(find.text('Team Ballys').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team Ballys').last); // the header
    await tester.pumpAndSettle();

    // Cancel while the keyboard is up: the dialog closes cleanly.
    await tester.tap(find.byTooltip('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Team B');
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Group name'), findsNothing);
    expect(groups.renamedTo, isNull);

    // Save renames it.
    await tester.tap(find.byTooltip('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Team B');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(groups.renamedTo, 'Team B');
  });

  testWidgets('typing @ in a group mentions a member', (tester) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Team Ballys').last);
    await tester.pumpAndSettle();

    final input = find.byType(TextField).last;
    await tester.enterText(input, 'Hi @ka');
    await tester.pumpAndSettle();
    // Only members whose name matches.
    expect(find.widgetWithText(ListTile, 'Kasun Silva'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Nimali Perera'), findsNothing);

    await tester.tap(find.widgetWithText(ListTile, 'Kasun Silva'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(input).controller!.text,
      'Hi @Kasun Silva ',
    );
    expect(find.widgetWithText(ListTile, 'Kasun Silva'), findsNothing);

    await tester.enterText(input, 'Hi @Kasun Silva can you check?');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();

    final sent = (await chats.fetchMessages('c6')).messages.last;
    expect(sent.text, 'Hi @Kasun Silva can you check?');
    expect(sent.mentions, [const Mention('2', 'Kasun Silva')]);
    // The name stands out in the bubble.
    final bubble = tester.widget<Text>(
      find.text('Hi @Kasun Silva can you check?'),
    );
    expect(bubble.textSpan, isNotNull);
  });

  testWidgets("a message's info scrolls to everyone who read it", (
    tester,
  ) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    await tester.tap(find.text('Team Ballys').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Meeting at 9');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    final sent = (await chats.fetchMessages('c6')).messages.last;
    chats.seen[sent.id] = [
      for (var i = 1; i <= 30; i++)
        ReadReceipt(userId: 'r$i', name: 'Reader $i', readAt: DateTime.now()),
    ];

    await tester.longPress(find.text('Meeting at 9'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Info'));
    await tester.pumpAndSettle();
    expect(find.text('Reader 1'), findsOneWidget);

    final sentAt = find.textContaining('Sent ');
    final top = tester.getTopLeft(sentAt);
    await tester.dragUntilVisible(
      find.text('Reader 30'),
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(ListView),
      ),
      const Offset(0, -150),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reader 30').hitTestable(), findsOneWidget);
    // When it was sent stays above them.
    expect(tester.getTopLeft(sentAt), top);
  });

  testWidgets('1:1 chats offer no @ list', (tester) async {
    await _pumpApp(tester);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'mail me @');
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('an unread group message naming the user shows @', (
    tester,
  ) async {
    Chat group({required bool mentionsMe}) => Chat(
      id: 'g1',
      user: const User(id: 'g1', name: 'Team'),
      isGroup: true,
      unreadCount: 1,
      lastMessage: Message(
        id: 'm1',
        text: 'Look @Demo User',
        time: DateTime(2026, 12, 7, 9),
        isMe: false,
        senderName: 'Kasun',
        mentions: [
          Mention(mentionsMe ? '+94771234567' : '+94770000000', 'Demo User'),
        ],
      ),
    );
    for (final mentionsMe in [true, false]) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: ChatTile(
                chat: group(mentionsMe: mentionsMe),
                myId: '+94771234567',
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('mentioned')),
        mentionsMe ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('a call from a chat shows the call screen, and the bar while '
      'it is closed', (tester) async {
    final calls = FakeCallsRepository();
    final rooms = <FakeCallMedia>[];
    await _pumpApp(tester, calls: calls, rooms: rooms);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Voice call'));
    await tester.pumpAndSettle();
    expect(find.byType(CallScreen), findsOneWidget);
    expect(calls.log, ['start c2 audio']);
    expect(find.text('Calling…'), findsOneWidget);

    rooms.single.emit(const RemoteJoined('+94771234568'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('0:03'), findsOneWidget);

    // Closed, the call goes on: the bar at the top goes back to it.
    await tester.tap(find.byTooltip('Back to chats'));
    await tester.pumpAndSettle();
    expect(find.byType(CallScreen), findsNothing);
    expect(find.byKey(const ValueKey('call-bar')), findsOneWidget);
    expect(find.textContaining('Kasun Silva · 0:0'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('call-bar')));
    await tester.pumpAndSettle();
    expect(find.byType(CallScreen), findsOneWidget);

    // WhatsApp's slashed mic, white while muted.
    await tester.tap(find.byTooltip('Mute'));
    await tester.pump();
    expect(rooms.single.log, contains('mic false'));
    expect(find.byTooltip('Unmute'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.call_end_rounded));
    await tester.pump();
    expect(find.text('Call ended'), findsOneWidget);
    expect(calls.log.last, 'end call-1');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(CallScreen), findsNothing);
    expect(find.byKey(const ValueKey('call-bar')), findsNothing);
    expect(find.text('Kasun Silva'), findsWidgets); // back in the chat
  });

  testWidgets('with a Bluetooth headset, a call picks where the audio goes', (
    tester,
  ) async {
    final alerts = FakeCallAlerts()
      ..routes = const AudioRoutes(
        available: [
          AudioRoute.bluetooth,
          AudioRoute.earpiece,
          AudioRoute.speaker,
        ],
        current: AudioRoute.bluetooth,
        bluetoothName: 'Galaxy Buds',
      );
    await _pumpApp(tester, calls: FakeCallsRepository(), alerts: alerts);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voice call'));
    await tester.pumpAndSettle();

    // Not a speaker switch, but WhatsApp's list of outputs.
    expect(find.text('Speaker'), findsNothing);
    expect(find.byIcon(Icons.bluetooth_audio_rounded), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('audio-output')));
    await tester.pumpAndSettle();
    expect(find.text('Audio output'), findsOneWidget);
    expect(find.text('Galaxy Buds'), findsOneWidget);
    expect(find.text('Phone'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('route-bluetooth')),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Speaker'));
    await tester.pumpAndSettle();
    expect(alerts.log.last, 'route call-1 speaker');
    expect(find.text('Audio output'), findsNothing);
    expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.call_end_rounded));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('share the screen on a call, as on WhatsApp', (tester) async {
    final rooms = <FakeCallMedia>[];
    await _pumpApp(tester, calls: FakeCallsRepository(), rooms: rooms);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Video call'));
    await tester.pumpAndSettle();
    rooms.single.emit(const RemoteJoined('+94771234568'));
    await tester.pump();
    await tester.pump(); // connected

    // In WhatsApp's ⋯ menu.
    Future<void> openMore() async {
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
    }

    // Asked first; "Cancel" shares nothing.
    await openMore();
    await tester.tap(find.byKey(const ValueKey('share-screen')));
    await tester.pumpAndSettle();
    expect(find.text('Share your screen?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(rooms.single.log, isNot(contains('screen true')));

    await openMore();
    await tester.tap(find.byKey(const ValueKey('share-screen')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start-sharing')));
    await tester.pumpAndSettle();
    expect(rooms.single.log.last, 'screen true');
    expect(find.text("You're sharing your screen"), findsOneWidget);
    await openMore();
    expect(find.text('Stop sharing'), findsOneWidget);
    // Back closes the menu, not the call.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Stop sharing'), findsNothing);
    expect(find.byType(CallScreen), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stop-sharing')));
    await tester.pumpAndSettle();
    expect(rooms.single.log.last, 'screen false');
    expect(find.text("You're sharing your screen"), findsNothing);
    await openMore();
    expect(find.text('Share screen'), findsOneWidget);

    // When it fails, it says so.
    rooms.single.shareError = StateError('no service');
    await tester.tap(find.byKey(const ValueKey('share-screen')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start-sharing')));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't share your screen."), findsOneWidget);

    await tester.tap(find.byIcon(Icons.call_end_rounded));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('a group call rings as on WhatsApp: who rang, "Mute", and '
      'Ignore or Join', (tester) async {
    final chats = DummyChatRepository(DummyChatSource());
    final calls = FakeCallsRepository();
    final rooms = <FakeCallMedia>[];
    await _pumpApp(
      tester,
      chats: chats,
      groups: _FakeGroups(chats),
      calls: calls,
      rooms: rooms,
    );
    await _login(tester);
    chats.callKeyCame('c6', 'g-call');
    unawaited(
      _container(tester)
          .read(callProvider.notifier)
          .incoming(
            const IncomingCall(
              callId: 'g-call',
              chatId: 'c6',
              isGroup: true,
              callerId: '2',
              callerName: 'Kasun Silva',
              chatTitle: 'Team Ballys',
            ),
          ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CallScreen), findsOneWidget);
    expect(find.text('Group call'), findsOneWidget);
    expect(find.text('Kasun Silva is ringing you'), findsOneWidget);
    expect(find.text('Ignore'), findsOneWidget);

    // Muted before joining, it joins muted.
    await tester.tap(find.byKey(const ValueKey('mute-before-answering')));
    await tester.pump();
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(calls.log, contains('join g-call'));
    expect(rooms.single.log, contains('mic false'));
    expect(find.byTooltip('Unmute'), findsOneWidget);
    expect(find.byTooltip('Participants'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.call_end_rounded));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('on a call: raise a hand, send emojis, and go to the chat', (
    tester,
  ) async {
    final rooms = <FakeCallMedia>[];
    await _pumpApp(tester, calls: FakeCallsRepository(), rooms: rooms);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voice call'));
    await tester.pumpAndSettle();
    final room = rooms.single;
    room.emit(const RemoteJoined('2'));
    await tester.pump();
    await tester.pump();

    Future<void> openMore() async {
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
    }

    await openMore();
    await tester.tap(find.byKey(const ValueKey('raise-hand')));
    await tester.pumpAndSettle();
    expect(room.log.last, 'signal {"type":"hand","raised":true}');
    await openMore();
    expect(find.text('Lower hand'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // Someone who joins late sees it too.
    room.emit(const RemoteJoined('3'));
    await tester.pump();
    expect(room.log.last, 'signal {"type":"hand","raised":true}');

    // The others' hands.
    room.emit(const RemoteSignal('2', HandSignal(raised: true)));
    await tester.pump();
    expect(find.text('Kasun Silva raised a hand'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Kasun Silva raised a hand'), findsNothing);

    // Emojis rise for a moment, the user's own and the others'.
    await openMore();
    await tester.tap(find.byKey(const ValueKey('react-👍')));
    await tester.pump();
    expect(room.log.last, 'signal {"type":"reaction","emoji":"👍"}');
    expect(find.text('👍'), findsOneWidget);
    room.emit(const RemoteSignal('2', ReactionSignal('🎉')));
    await tester.pump();
    expect(find.text('🎉'), findsOneWidget);
    await tester.pump(FloatingEmoji.duration);
    await tester.pumpAndSettle();
    expect(find.text('🎉'), findsNothing);
    expect(find.text('👍'), findsNothing);

    // "Send message": the chat, with the call going on.
    await openMore();
    await tester.tap(find.byKey(const ValueKey('send-message')));
    await tester.pumpAndSettle();
    expect(find.byType(CallScreen), findsNothing);
    expect(find.byKey(const ValueKey('call-bar')), findsOneWidget);
    expect(find.byType(ChatScreen), findsOneWidget);

    await _container(tester).read(callProvider.notifier).hangUp();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('a call on hold says so, as on WhatsApp, with End and Resume', (
    tester,
  ) async {
    final rooms = <FakeCallMedia>[];
    final alerts = FakeCallAlerts();
    final calls = FakeCallsRepository();
    await _pumpApp(tester, calls: calls, rooms: rooms, alerts: alerts);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voice call'));
    await tester.pumpAndSettle();
    rooms.single.emit(const RemoteJoined('2'));
    await tester.pump();
    await tester.pump();

    String status() =>
        tester.widget<Text>(find.byKey(const ValueKey('call-status'))).data!;
    final mute = find.byWidgetPredicate(
      (widget) => widget is CallBarButton && widget.tooltip == 'Mute',
    );
    final resume = find.byKey(const ValueKey('resume-call'));
    final end = find.byKey(const ValueKey('end-held-call'));
    Future<void> hold() async {
      alerts.act(const CallHeld('call-1', true));
      await tester.pump();
      await tester.pump();
    }

    // The user answered a normal call: End and Resume take the buttons'
    // place.
    await hold();
    expect(status(), 'On hold');
    expect(find.text('Call on hold'), findsOneWidget);
    expect(resume, findsOneWidget);
    expect(end, findsOneWidget);
    expect(mute, findsNothing);

    // Away from the call screen, the bar says so too.
    await tester.tap(find.byTooltip('Back to chats'));
    await tester.pumpAndSettle();
    expect(find.text('Kasun Silva · On hold'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('call-bar')));
    await tester.pumpAndSettle();

    // Resume: the phone takes it off hold.
    await tester.tap(resume);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(alerts.log, contains('resume call-1'));
    expect(status(), isNot('On hold'));
    expect(resume, findsNothing);
    expect(tester.widget<CallBarButton>(mute).onPressed, isNotNull);

    // A phone that won't resume it, e.g. while the other call goes on.
    await hold();
    alerts.resumes = false;
    await tester.tap(resume);
    await tester.pump(CallController.resumeWait);
    await tester.pump();
    expect(
      find.text("Couldn't resume the call. Try again after the other call."),
      findsOneWidget,
    );
    expect(status(), 'On hold');
    await tester.pump(const Duration(seconds: 3));

    // End hangs up.
    await tester.tap(end);
    await tester.pump();
    expect(calls.log.last, 'end call-1');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets("the other phone's hold: it says so, and this one's buttons "
      'stay', (tester) async {
    final rooms = <FakeCallMedia>[];
    await _pumpApp(tester, calls: FakeCallsRepository(), rooms: rooms);
    await _login(tester);
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voice call'));
    await tester.pumpAndSettle();
    rooms.single.emit(const RemoteJoined('2'));
    await tester.pump();
    await tester.pump();

    rooms.single.emit(const RemoteSignal('2', HoldSignal(held: true)));
    await tester.pump();
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('call-status'))).data,
      'On hold',
    );
    // In the middle too, under their photo.
    expect(find.byKey(const ValueKey('on-hold')), findsOneWidget);
    expect(find.bySemanticsLabel('Kasun Silva on hold'), findsOneWidget);
    expect(find.byKey(const ValueKey('resume-call')), findsNothing);
    expect(find.byTooltip('Mute'), findsOneWidget);

    rooms.single.emit(const RemoteSignal('2', HoldSignal(held: false)));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('on-hold')), findsNothing);
    rooms.single.emit(const RemoteSignal('2', HoldSignal(held: true)));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byTooltip('Back to chats'));
    await tester.pumpAndSettle();
    expect(find.text('Kasun Silva · On hold'), findsOneWidget);

    await _container(tester).read(callProvider.notifier).hangUp();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets("in a group call, a tile shows who's on hold", (tester) async {
    Future<void> tile({required bool onHold, bool compact = false}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: compact ? 90 : 220,
                height: compact ? 120 : 300,
                child: CallTile(
                  compact: compact,
                  person: CallPerson(
                    id: '2',
                    user: const User(id: '2', name: 'Kasun Silva'),
                    onHold: onHold,
                  ),
                ),
              ),
            ),
          ),
        );

    await tile(onHold: false);
    expect(find.byKey(const ValueKey('on-hold')), findsNothing);
    await tile(onHold: true);
    expect(find.byKey(const ValueKey('on-hold')), findsOneWidget);
    expect(find.text('On hold'), findsOneWidget);
    expect(find.bySemanticsLabel('Kasun Silva on hold'), findsOneWidget);
    // A small tile: the pause sign alone.
    await tile(onHold: true, compact: true);
    expect(find.text('On hold'), findsNothing);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
  });

  testWidgets('a call that was not answered, or declined, says "No answer" '
      'to the caller, and only a call to someone is missed', (tester) async {
    CallLogEntry call(String name, CallLogStatus status, {bool out = false}) =>
        CallLogEntry(
          callId: name,
          chatId: 'c1',
          time: DateTime.now().subtract(const Duration(minutes: 5)),
          outgoing: out,
          status: status,
          others: [User(id: name, name: name)],
        );
    await _pumpApp(
      tester,
      calls: FakeCallsRepository()
        ..recent = [
          call('Rang out', CallLogStatus.missed, out: true),
          call('Turned down', CallLogStatus.declined, out: true),
          call('Missed', CallLogStatus.missed),
        ],
    );
    await _login(tester);
    await tester.tap(find.text('Calls'));
    await tester.pumpAndSettle();
    expect(find.textContaining('· No answer'), findsNWidgets(2));
    expect(find.textContaining('· Missed'), findsOneWidget);
    expect(find.textContaining('eclined'), findsNothing);
    Color? colour(String name) =>
        tester.widget<Text>(find.text(name)).style?.color;
    expect(colour('Rang out'), isNot(Colors.redAccent));
    expect(colour('Turned down'), isNot(Colors.redAccent));
    expect(colour('Missed'), Colors.redAccent);
  });

  testWidgets('the Calls tab lists recent calls and calls back', (
    tester,
  ) async {
    final calls = FakeCallsRepository()
      ..recent = [
        CallLogEntry(
          callId: 'old',
          chatId: 'c1',
          time: DateTime.now().subtract(const Duration(minutes: 5)),
          type: CallType.video,
          status: CallLogStatus.missed,
          others: const [User(id: '+94771234568', name: 'Kasun Silva')],
        ),
      ];
    await _pumpApp(tester, calls: calls);
    await _login(tester);
    await tester.tap(find.text('Calls'));
    await tester.pumpAndSettle();
    expect(find.text('Kasun Silva'), findsOneWidget);
    expect(find.textContaining('Missed'), findsOneWidget);
    expect(find.byIcon(Icons.call_missed_rounded), findsOneWidget);

    await tester.tap(find.byTooltip('Video call'));
    await tester.pumpAndSettle();
    expect(calls.log, ['start c1 video']);
    expect(find.byType(CallScreen), findsOneWidget);
    await tester.tap(find.byIcon(Icons.call_end_rounded));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('a chat is muted and unmuted from the list or its menu', (
    tester,
  ) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    Finder tile(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(ChatTile));
    String idOf(String name) => tester.widget<ChatTile>(tile(name)).chat.id;
    Finder mutedIcon(String name) => find.descendant(
      of: tile(name),
      matching: find.byKey(const ValueKey('muted')),
    );
    final nimali = idOf('Nimali Perera');
    expect(find.text('Unread 2'), findsOneWidget);

    await tester.longPress(tile('Nimali Perera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mute notifications'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Calls still ring'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mute-1w')));
    await tester.tap(find.text('Mute'));
    await tester.pumpAndSettle();
    expect(chats.mutes, [(nimali, MuteFor.week)]);
    expect(mutedIcon('Nimali Perera'), findsOneWidget);
    // Still unread, but not counted.
    expect(find.text('Unread 1'), findsOneWidget);

    await tester.longPress(tile('Nimali Perera'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Muted until'), findsOneWidget);
    await tester.tap(find.text('Unmute notifications'));
    await tester.pumpAndSettle();
    expect(chats.mutes.last, (nimali, null));
    expect(mutedIcon('Nimali Perera'), findsNothing);
    expect(find.text('Unread 2'), findsOneWidget);

    // From the chat's own menu.
    final kasun = idOf('Kasun Silva');
    await tester.tap(find.text('Kasun Silva'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mute notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mute-always')));
    await tester.tap(find.text('Mute'));
    await tester.pumpAndSettle();
    expect(chats.mutes.last, (kasun, MuteFor.always));
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Unmute notifications'), findsOneWidget);
  });

  testWidgets('a one-to-one chat is deleted, from the list or its menu; a '
      'group offers "Exit group" instead', (tester) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    Finder tile(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(ChatTile));
    String idOf(String name) => tester.widget<ChatTile>(tile(name)).chat.id;

    // A group can't be deleted: it's left.
    await tester.longPress(tile('Team Ballys'));
    await tester.pumpAndSettle();
    expect(find.text('Delete chat'), findsNothing);
    expect(find.text('Exit group'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20)); // close the sheet
    await tester.pumpAndSettle();

    final nimali = idOf('Nimali Perera');
    await tester.longPress(tile('Nimali Perera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete chat'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this chat?'), findsOneWidget);
    expect(
      find.textContaining('Nimali Perera will still have them'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Delete chat'));
    await tester.pumpAndSettle();
    expect(chats.deleted.single.$1, nimali);
    expect(find.text('Nimali Perera'), findsNothing);

    // From inside the chat: what it showed is forgotten too.
    final kasun = idOf('Kasun Silva');
    await tester.tap(find.text('Kasun Silva'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete chat'));
    await tester.pumpAndSettle();
    expect(chats.deleted.last.$1, kasun);
    expect(chats.deleted.last.$2, isNotEmpty);
    expect(find.byType(ChatTile), findsWidgets); // back at the list
    expect(find.text('Kasun Silva'), findsNothing);
  });

  testWidgets('a hidden chat waits under "Hidden chats", opens from there, '
      'and comes back on Undo or when unhidden, not with a new message', (
    tester,
  ) async {
    final chats = DummyChatRepository(DummyChatSource());
    final push = FakePushService();
    final notifications = FakeMessageNotifications();
    await _pumpApp(
      tester,
      chats: chats,
      push: push,
      notifications: notifications,
    );
    await _login(tester);
    Finder tile(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(ChatTile));
    final team = tester.widget<ChatTile>(tile('Team Ballys')).chat.id;
    Future<void> hide(String name) async {
      await tester.longPress(tile(name));
      await tester.pumpAndSettle();
      expect(find.text('Hidden and silent until you unhide it'), findsOne);
      await tester.tap(find.text('Hide chat'));
      await tester.pumpAndSettle();
      expect(tile(name), findsNothing);
    }

    Future<void> openHidden() async {
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hidden chats'));
      await tester.pump(const Duration(milliseconds: 400)); // fetched
      await tester.pumpAndSettle();
    }

    // Undo puts it straight back.
    await hide('Nimali Perera');
    expect(find.text('Chat hidden'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(tile('Nimali Perera'), findsOneWidget);

    await hide('Nimali Perera');
    await hide('Team Ballys');
    // Undo goes away by itself after 4 s.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    await openHidden();
    expect(tile('Nimali Perera'), findsOneWidget);
    expect(tile('Team Ballys'), findsOneWidget);

    // Opened from there, a hidden group is still a group.
    await tester.tap(tile('Team Ballys'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Exit group'), findsOneWidget);
    await tester.tapAt(const Offset(200, 700)); // close the menu
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(tile('Team Ballys'), findsOneWidget); // still hidden

    await tester.longPress(tile('Nimali Perera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unhide chat'));
    await tester.pumpAndSettle();
    expect(find.text('Nimali Perera is back in your chats'), findsOneWidget);
    expect(tile('Nimali Perera'), findsNothing);

    // A new message shows there at once, and nowhere else.
    Future<void> receive(String id, String text) async {
      chats.receive(
        team,
        Message(
          id: id,
          text: text,
          time: DateTime.now(),
          isMe: false,
          senderId: '2',
          senderName: 'Kasun Silva',
        ),
      );
      push.arrive({
        'msg_type': '11',
        'action': 'new_message',
        'chatId': team,
        'messageId': id,
        'senderId': '2',
        'senderName': 'Kasun Silva',
        'silent': 'true',
      });
      await tester.pump(const Duration(milliseconds: 400)); // refreshed
      await tester.pumpAndSettle();
    }

    // Its line in the list says "typing…" all along.
    Chat shown() => tester.widget<ChatTile>(tile('Team Ballys')).chat;
    final unread = shown().unreadCount;
    await receive('new1', 'Heta meeting eka 9ta');
    expect(shown().lastMessage!.text, 'Heta meeting eka 9ta');
    expect(shown().unreadCount, unread + 1);
    expect(notifications.shown, isEmpty);

    // Writing in it doesn't bring it back either.
    await tester.pump(const Duration(seconds: 5)); // the snack bar goes
    await tester.pumpAndSettle();
    await tester.tap(tile('Team Ballys'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Hari');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump(const Duration(milliseconds: 400)); // sent
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 400)); // refreshed
    await tester.pumpAndSettle();
    expect(shown().lastMessage!.text, 'Hari');

    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 400)); // refreshed
    await tester.pumpAndSettle();
    expect(tile('Nimali Perera'), findsOneWidget);
    expect(tile('Team Ballys'), findsNothing);
    await receive('new2', 'Amathaka karanna epa');
    expect(tile('Team Ballys'), findsNothing);
    expect(notifications.shown, isEmpty);

    // Only the user does.
    await openHidden();
    expect(shown().lastMessage!.text, 'Amathaka karanna epa');
    await tester.longPress(tile('Team Ballys'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unhide chat'));
    await tester.pumpAndSettle();
    expect(find.text('No hidden chats'), findsOneWidget);
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 400)); // refreshed
    await tester.pumpAndSettle();
    expect(tile('Team Ballys'), findsOneWidget);
  });

  testWidgets('blocking someone takes their chat off the list and closes it '
      'to messages and calls, until they are unblocked', (tester) async {
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(
      tester,
      chats: chats,
      overrides: [
        blocksRepositoryProvider.overrideWithValue(FakeBlocks(chats)),
      ],
    );
    await _login(tester);
    Finder tile(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(ChatTile));
    // The server's answers take a moment.
    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    Future<void> confirm(String action) async {
      await tester.tap(find.widgetWithText(TextButton, action));
      await settle();
    }

    // A group can't be blocked.
    await tester.longPress(tile('Team Ballys'));
    await tester.pumpAndSettle();
    expect(find.text('Block'), findsNothing);
    await tester.tapAt(const Offset(20, 20)); // close the sheet
    await tester.pumpAndSettle();

    // From the list, asking first.
    expect(find.text('Unread 2'), findsOneWidget);
    for (final answer in ['Cancel', 'Block']) {
      await tester.longPress(tile('Nimali Perera'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Block'));
      await tester.pumpAndSettle();
      expect(find.text('Block Nimali Perera?'), findsOneWidget);
      await confirm(answer);
      expect(
        tile('Nimali Perera'),
        answer == 'Cancel' ? findsOneWidget : findsNothing,
      );
    }
    expect(find.text('Nimali Perera blocked'), findsOneWidget);
    expect(find.text('Unread 1'), findsOneWidget);

    // From the chat: it stays open, with no way to write or call.
    await tester.tap(tile('Kasun Silva'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Voice call'), findsOneWidget);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Block'));
    await tester.pumpAndSettle();
    await confirm('Block');
    expect(find.text('You blocked Kasun Silva.'), findsOneWidget);
    expect(find.text('Blocked'), findsOneWidget); // instead of "online"
    expect(find.byType(MessageInput), findsNothing);
    expect(find.byTooltip('Voice call'), findsNothing);
    expect(find.byTooltip('Video call'), findsNothing);

    await tester.tap(find.text('Unblock'));
    await settle();
    expect(find.byType(MessageInput), findsOneWidget);
    expect(find.byTooltip('Voice call'), findsOneWidget);

    // Blocked on another device: the server refuses, and the chat says so.
    chats.blocked.add('2');
    await tester.enterText(find.byType(TextField), 'Hi');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await settle();
    expect(find.text('You blocked this person.'), findsOneWidget);
    expect(find.text('You blocked Kasun Silva.'), findsOneWidget);
    expect(find.byType(MessageInput), findsNothing);
    await tester.pageBack();
    await settle();
    expect(tile('Kasun Silva'), findsNothing);

    // Settings lists them; unblocking brings the chat back.
    await _openSettings(tester);
    await tester.tap(find.text('Blocked users'));
    await settle();
    expect(find.byKey(const ValueKey('blocked-1')), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('blocked-1')),
        matching: find.text('Unblock'),
      ),
    );
    await settle();
    expect(find.text('No blocked users'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await settle();
    expect(tile('Nimali Perera'), findsOneWidget);
    expect(tile('Kasun Silva'), findsNothing);
  });

  group('a chat opens at its unread messages, as on WhatsApp', () {
    const amali = User(id: '+94770000041', name: 'Amali Fernando');
    // [count] messages, the last [unread] of them from Amali and unread.
    DummyChatRepository serving(int count, {required int unread}) {
      bool mine(int i) => i <= count - unread && i.isEven;
      return DummyChatRepository(DummyChatSource())
        ..serve(Chat(id: 'u', user: amali, unreadCount: unread), [
          for (var i = 1; i <= count; i++)
            Message(
              id: 'm$i',
              text: 'Message $i',
              time: DateTime.now().subtract(Duration(minutes: count - i + 1)),
              isMe: mine(i),
              senderId: mine(i) ? 'me' : amali.id,
              cursor: i,
              status: MessageStatus.read,
            ),
        ]);
    }

    final bar = find.byKey(const ValueKey('unread-bar'));
    final toNewest = find.byTooltip('Go to the newest message');
    Future<void> open(WidgetTester tester, DummyChatRepository chats) async {
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(find.text(amali.name));
      await tester.pumpAndSettle();
    }

    Rect listArea(WidgetTester tester) => tester.getRect(
      find.byWidgetPredicate((w) => w is ListView && w.reverse),
    );

    testWidgets('under a bar saying how many, at the top of the screen', (
      tester,
    ) async {
      await open(tester, serving(40, unread: 25));
      expect(find.text('25 unread messages'), findsOneWidget);
      // The bar is just above the first unread one, at the top.
      final barAt = tester.getRect(bar);
      expect(barAt.top - listArea(tester).top, lessThan(30));
      expect(
        tester.getRect(find.text('Message 16')).top,
        greaterThan(barAt.bottom),
      );
      expect(find.text('Message 15').hitTestable(), findsNothing);
      expect(find.text('Message 40').hitTestable(), findsNothing);
      expect(toNewest, findsOneWidget);

      // It stays while reading down.
      await tester.tap(toNewest);
      await tester.pumpAndSettle();
      expect(find.text('Message 40').hitTestable(), findsOneWidget);
      await tester.drag(find.text('Message 40'), const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(bar, findsOneWidget);
    });

    testWidgets('few enough to fit: at the newest, with the bar', (
      tester,
    ) async {
      await open(tester, serving(40, unread: 10));
      expect(find.text('10 unread messages').hitTestable(), findsOneWidget);
      expect(
        tester.getRect(find.text('Message 31')).top,
        greaterThan(tester.getRect(bar).bottom),
      );
      expect(find.text('Message 40').hitTestable(), findsOneWidget);
      expect(toNewest, findsNothing);
    });

    testWidgets('one unread', (tester) async {
      await open(tester, serving(40, unread: 1));
      expect(find.text('1 unread message').hitTestable(), findsOneWidget);
      expect(find.text('Message 40').hitTestable(), findsOneWidget);
    });

    testWidgets('more than a page: older pages load until the first', (
      tester,
    ) async {
      final chats = serving(90, unread: 55)..pageSize = 20;
      await open(tester, chats);
      expect(find.text('55 unread messages'), findsOneWidget);
      expect(
        tester.getRect(find.text('Message 36')).top,
        greaterThan(tester.getRect(bar).bottom),
      );
      expect(find.text('Message 35').hitTestable(), findsNothing);
    });

    testWidgets('none unread: no bar, at the newest', (tester) async {
      await open(tester, serving(40, unread: 0));
      expect(bar, findsNothing);
      expect(find.text('Message 40').hitTestable(), findsOneWidget);
    });
  });

  group("a group's mentions of the user, as on WhatsApp", () {
    const me = '+94771234567';
    const team = User(id: 'gm', name: 'Weekend Team');
    const kasun = User(id: '+94770000051', name: 'Kasun Silva');
    // [count] messages from Kasun, the last [unread] of them unread; those
    // in [naming] name the user with "@".
    DummyChatRepository serving(
      int count, {
      required int unread,
      Set<int> naming = const {},
    }) => DummyChatRepository(DummyChatSource(), myId: me)
      ..serve(
        Chat(
          id: team.id,
          user: team,
          isGroup: true,
          unreadCount: unread,
          members: const [ChatMember(kasun)],
        ),
        [
          for (var i = 1; i <= count; i++)
            Message(
              id: 'm$i',
              text: naming.contains(i) ? 'Message $i @Demo User' : 'Message $i',
              time: DateTime.now().subtract(Duration(minutes: count - i + 1)),
              isMe: false,
              senderId: kasun.id,
              senderName: kasun.name,
              cursor: i,
              mentions: [
                if (naming.contains(i)) const Mention(me, 'Demo User'),
              ],
            ),
        ],
      );

    final toMention = find.byKey(const ValueKey('to-mention'));
    String mentionCount(WidgetTester tester) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('mention-count')),
            matching: find.byType(Text),
          ),
        )
        .data!;
    Finder said(int i) =>
        find.textContaining('Message $i', findRichText: true).hitTestable();

    Finder at(String name) => find.descendant(
      of: find.widgetWithText(ChatTile, name),
      matching: find.byKey(const ValueKey('mentioned')),
    );

    testWidgets('the chat list shows @ for an unread one before the last', (
      tester,
    ) async {
      final chats = serving(10, unread: 3, naming: {8});
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.pumpAndSettle();
      expect(at(team.name), findsOneWidget);
      expect(chats.mentionsAsked, contains(team.id));
    });

    testWidgets('but not for one already read', (tester) async {
      await _pumpApp(tester, chats: serving(10, unread: 2, naming: {7}));
      await _login(tester);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ChatTile, team.name), findsOneWidget);
      expect(at(team.name), findsNothing);
    });

    testWidgets('in the chat, "@" goes to each one in turn, with how many', (
      tester,
    ) async {
      // Message 5 was read before; 16 to 60 are unread, and the chat
      // opens at 16.
      await _pumpApp(
        tester,
        chats: serving(60, unread: 45, naming: {5, 40, 58}),
      );
      await _login(tester);
      await tester.tap(find.text(team.name));
      await tester.pumpAndSettle();
      expect(said(16), findsWidgets);
      expect(said(40), findsNothing);
      expect(said(58), findsNothing);
      expect(toMention, findsOneWidget);
      expect(mentionCount(tester), '2');

      await tester.tap(toMention);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(said(40), findsWidgets);
      expect(mentionCount(tester), '1');

      await tester.tap(toMention);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(said(58), findsWidgets);
      expect(toMention, findsNothing);
    });

    testWidgets('scrolling to one sees it, and the count goes down', (
      tester,
    ) async {
      await _pumpApp(tester, chats: serving(40, unread: 25, naming: {39}));
      await _login(tester);
      await tester.tap(find.text(team.name));
      await tester.pumpAndSettle();
      expect(mentionCount(tester), '1');
      // Going to the newest passes it by without seeing it...
      await tester.tap(find.byTooltip('Go to the newest message'));
      await tester.pumpAndSettle();
      // ...but there it's on screen.
      expect(said(39), findsWidgets);
      expect(toMention, findsNothing);
    });

    testWidgets('one that comes while up among older messages joins "@"', (
      tester,
    ) async {
      final chats = serving(40, unread: 0);
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(find.text(team.name));
      await tester.pumpAndSettle();
      Message naming(int i) => Message(
        id: 'm$i',
        text: 'Message $i @Demo User',
        time: DateTime.now(),
        isMe: false,
        senderId: kasun.id,
        senderName: kasun.name,
        cursor: i,
        mentions: const [Mention(me, 'Demo User')],
      );

      // At the newest, it's seen as it comes.
      chats.receive(team.id, naming(41));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(said(41), findsWidgets);
      expect(toMention, findsNothing);

      await tester.drag(said(41).first, const Offset(0, 1500));
      await tester.pumpAndSettle();
      chats.receive(team.id, naming(42));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(mentionCount(tester), '1');
      await tester.tap(toMention);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(said(42), findsWidgets);
      expect(toMention, findsNothing);
    });

    testWidgets('one on screen when the chat opens needs no "@"', (
      tester,
    ) async {
      await _pumpApp(tester, chats: serving(40, unread: 25, naming: {17}));
      await _login(tester);
      await tester.tap(find.text(team.name));
      await tester.pumpAndSettle();
      expect(said(17), findsWidgets);
      expect(toMention, findsNothing);
    });
  });

  group(
    "a one-to-one chat's header opens the contact's info, as on WhatsApp",
    () {
      const amali = User(
        id: '+94770000041',
        name: 'Amali Fernando',
        about: 'Busy at work',
      );
      const kasun = User(id: '+94770000042', name: 'Kasun');
      DummyChatRepository serving() => DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'a', user: amali), [
          Message(
            id: 'hi',
            text: 'Hi',
            time: DateTime.now().subtract(const Duration(minutes: 9)),
            isMe: false,
            senderId: amali.id,
            cursor: 1,
          ),
          Message(
            id: 'p1',
            text: '',
            time: DateTime.now().subtract(const Duration(minutes: 5)),
            isMe: false,
            senderId: amali.id,
            cursor: 2,
            attachment: const MessageAttachment(
              kind: AttachmentKind.image,
              id: 'a-p1',
              url: '/uploads/p1',
              key: 'key',
              digest: 'digest',
              fileName: 'p1.jpg',
              mime: 'image/jpeg',
              size: 1000,
            ),
          ),
        ])
        ..serve(
          const Chat(
            id: 'g',
            user: User(id: 'g', name: 'Kandy trip'),
            isGroup: true,
            members: [ChatMember(amali), ChatMember(kasun)],
          ),
          [
            Message(
              id: 'g1',
              text: 'Leaving at six',
              time: DateTime.now().subtract(const Duration(minutes: 30)),
              isMe: false,
              senderId: kasun.id,
              cursor: 1,
            ),
          ],
        );

      final info = find.byType(ContactInfoScreen);
      Future<void> openInfo(
        WidgetTester tester,
        DummyChatRepository chats, {
        List<Override> overrides = const [],
        AttachmentRepository? attachments,
        ApiClient? api,
      }) async {
        await _pumpApp(
          tester,
          chats: chats,
          api: api,
          overrides: overrides,
          attachments: attachments ?? _FakeAttachments(),
        );
        await _login(tester);
        await tester.tap(find.text(amali.name));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text(amali.name),
          ),
        );
        await tester.pumpAndSettle();
        expect(info, findsOneWidget);
      }

      Finder inInfo(Finder what) => find.descendant(of: info, matching: what);
      Future<void> showTab(WidgetTester tester, String tab) async {
        await tester.tap(
          find.descendant(of: find.byType(TabBar), matching: find.text(tab)),
        );
        await tester.pumpAndSettle();
      }

      // Amali's photo, document and link, long ago: the chat opens far
      // below them.
      DummyChatRepository withMedia() {
        var n = 0;
        Message said(
          String id, {
          String text = '',
          MessageAttachment? attachment,
        }) {
          n++;
          return Message(
            id: id,
            text: text,
            time: DateTime.now().subtract(Duration(minutes: 100 - n)),
            isMe: false,
            senderId: amali.id,
            cursor: n,
            attachment: attachment,
          );
        }

        MessageAttachment file(AttachmentKind kind, String name, String mime) =>
            MessageAttachment(
              kind: kind,
              id: 'a-$name',
              url: '/uploads/$name',
              key: 'key',
              digest: 'digest',
              fileName: name,
              mime: mime,
              size: 2048,
            );
        return DummyChatRepository(DummyChatSource())
          ..serve(const Chat(id: 'a', user: amali), [
            said(
              'photo',
              attachment: file(AttachmentKind.image, 'beach.jpg', 'image/jpeg'),
            ),
            said(
              'doc',
              attachment: file(
                AttachmentKind.file,
                'Invoice.pdf',
                'application/pdf',
              ),
            ),
            said('link', text: 'The menu: www.example.com/menu'),
            for (var i = 0; i < 30; i++) said('t$i', text: 'Message $i'),
          ]);
      }

      final sheet = find.byType(BottomSheet);
      List<String> offered(WidgetTester tester) => [
        for (final tile in tester.widgetList<ListTile>(
          find.descendant(of: sheet, matching: find.byType(ListTile)),
        ))
          (tile.title! as Text).data!,
      ];
      Future<void> choose(WidgetTester tester, String action) async {
        await tester.tap(
          find.descendant(of: sheet, matching: find.text(action)),
        );
        await tester.pumpAndSettle();
      }

      Future<void> scrollTo(WidgetTester tester, Finder what) =>
          tester.scrollUntilVisible(
            // On screen, not just built.
            what.hitTestable(),
            150,
            scrollable: inInfo(find.byType(Scrollable)).first,
          );

      testWidgets('who they are, buttons to call them or search, their photos, '
          'and groups in common', (tester) async {
        await openInfo(tester, serving());
        for (final text in [
          'Amali Fernando',
          '+94 77 000 0041',
          'Busy at work',
          'About',
          'Audio',
          'Video',
          'Search',
          'Media, links and docs',
        ]) {
          expect(inInfo(find.text(text)), findsOneWidget, reason: text);
        }
        expect(inInfo(find.byKey(const ValueKey('media-p1'))), findsOneWidget);
        await scrollTo(tester, inInfo(find.text('Kandy trip')));
        expect(inInfo(find.text('1 group in common')), findsOneWidget);
        expect(inInfo(find.text('Amali Fernando, Kasun')), findsOneWidget);
        await scrollTo(tester, inInfo(find.text('Delete chat')));
        expect(inInfo(find.text('Encryption')), findsOneWidget);
        expect(inInfo(find.text('Block Amali Fernando')), findsOneWidget);

        // A photo opens the gallery.
        await tester.drag(
          inInfo(find.byType(Scrollable)).first,
          const Offset(0, 2000),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('media-p1')));
        await tester.pumpAndSettle();
        expect(find.byType(PhotoGalleryScreen), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();

        // "Search" searches the chat.
        await tester.tap(inInfo(find.text('Search')));
        await tester.pumpAndSettle();
        expect(info, findsNothing);
        expect(find.widgetWithText(TextField, 'Search…'), findsOneWidget);
      });

      testWidgets('mute, favourite, block and delete from there', (
        tester,
      ) async {
        final chats = serving();
        await openInfo(
          tester,
          chats,
          overrides: [
            blocksRepositoryProvider.overrideWithValue(FakeBlocks(chats)),
          ],
        );
        bool canCall() =>
            tester
                .widget<InkWell>(
                  find
                      .ancestor(
                        of: inInfo(find.text('Audio')),
                        matching: find.byType(InkWell),
                      )
                      .first,
                )
                .onTap !=
            null;
        expect(canCall(), isTrue);
        await tester.tap(inInfo(find.text('Mute notifications')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('mute-1w')));
        await tester.tap(find.text('Mute'));
        await tester.pumpAndSettle();
        expect(chats.mutes, [('a', MuteFor.week)]);
        expect(inInfo(find.textContaining('Muted until')), findsOneWidget);
        await tester.tap(inInfo(find.text('Mute notifications')));
        await tester.pumpAndSettle();
        expect(chats.mutes.last, ('a', null));

        await tester.tap(inInfo(find.text('Add to favourites')));
        await tester.pumpAndSettle();
        expect(inInfo(find.text('Remove from favourites')), findsOneWidget);
        expect(chats.favouritesAsked, [('a', true)]);

        await scrollTo(tester, inInfo(find.text('Block Amali Fernando')));
        await tester.tap(inInfo(find.text('Block Amali Fernando')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Block'));
        await tester.pumpAndSettle();
        expect(chats.blocked, contains(amali.id));
        // Not to be called, until unblocked.
        await tester.drag(
          inInfo(find.byType(Scrollable)).first,
          const Offset(0, 2000),
        );
        await tester.pumpAndSettle();
        expect(canCall(), isFalse);
        await scrollTo(tester, inInfo(find.text('Unblock Amali Fernando')));
        expect(inInfo(find.text('Unblock Amali Fernando')), findsOneWidget);
        await tester.tap(inInfo(find.text('Unblock Amali Fernando')));
        await tester.pumpAndSettle();
        expect(chats.blocked, isNot(contains(amali.id)));

        await scrollTo(tester, inInfo(find.text('Delete chat')));
        await tester.tap(inInfo(find.text('Delete chat')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Delete chat'));
        await tester.pumpAndSettle();
        expect(chats.deleted.map((d) => d.$1), ['a']);
        // Back on the chat list.
        expect(info, findsNothing);
        expect(find.byType(ChatScreen), findsNothing);
      });

      testWidgets('"Media, links and docs": photos, videos, documents, voice '
          'and links, each in its tab, older ones loaded too', (tester) async {
        var n = 0;
        MessageAttachment file(AttachmentKind kind, String name) =>
            MessageAttachment(
              kind: kind,
              id: 'a-$name',
              url: '/uploads/$name',
              key: 'key',
              digest: 'digest',
              fileName: name,
              size: 2048,
            );
        Message said({
          String text = '',
          MessageAttachment? attachment,
          MessageLink? link,
        }) => Message(
          id: 'n${++n}',
          text: text,
          time: DateTime.now().subtract(Duration(minutes: 200 - n)),
          isMe: false,
          senderId: amali.id,
          cursor: n,
          attachment: attachment,
          link: link,
        );
        final chats = DummyChatRepository(DummyChatSource())
          ..serve(const Chat(id: 'a', user: amali), [
            // Long ago: on older pages.
            said(attachment: file(AttachmentKind.image, 'beach.jpg')),
            said(attachment: file(AttachmentKind.video, 'waves.mp4')),
            said(attachment: file(AttachmentKind.file, 'Invoice.pdf')),
            said(attachment: file(AttachmentKind.voice, 'voice.m4a')),
            said(text: 'The menu: www.example.com/menu'),
            said(
              text: 'Tickets https://ballys.lk/tickets',
              link: MessageLink(
                url: 'https://ballys.lk/tickets',
                title: 'Ballys tickets',
              ),
            ),
            for (var i = 0; i < 25; i++) said(text: 'Message $i'),
          ])
          ..pageSize = 10;
        await _pumpApp(tester, chats: chats, attachments: _FakeAttachments());
        await _login(tester);
        await tester.tap(find.text(amali.name));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text(amali.name),
          ),
        );
        await tester.pumpAndSettle();
        // Not all of the chat is here yet: no count.
        expect(find.byKey(const ValueKey('media-count')), findsNothing);

        await tester.tap(find.text('Media, links and docs'));
        await tester.pumpAndSettle();
        final screen = find.byType(ChatMediaScreen);
        expect(screen, findsOneWidget);
        expect(find.byKey(const ValueKey('media-loading')), findsNothing);
        Future<void> show(String tab) async {
          await tester.tap(
            find.descendant(of: find.byType(TabBar), matching: find.text(tab)),
          );
          await tester.pumpAndSettle();
        }

        expect(find.text('This month'), findsWidgets);
        expect(find.byKey(const ValueKey('photo-n1')), findsOneWidget);
        await show('Videos');
        expect(find.byKey(const ValueKey('video-n2')), findsOneWidget);
        await show('Docs');
        expect(find.text('Invoice.pdf'), findsOneWidget);
        await show('Voice');
        expect(find.byKey(const ValueKey('voice-n4')), findsOneWidget);
        await show('Links');
        expect(find.text('https://www.example.com/menu'), findsOneWidget);
        // A preview, small beside its title in a list.
        expect(find.text('Ballys tickets'), findsOneWidget);
        expect(
          tester.widget<MessageLinkCard>(find.byType(MessageLinkCard)).compact,
          isTrue,
        );
        // Each kind in its own tab only.
        expect(find.text('Invoice.pdf'), findsNothing);

        await show('Photos');
        await tester.tap(find.byKey(const ValueKey('photo-n1')));
        await tester.pumpAndSettle();
        expect(find.byType(PhotoGalleryScreen), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();

        // Back on the contact's info: the whole chat is loaded now.
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.byKey(const ValueKey('media-count'))).data,
          '6',
        );
      });

      testWidgets('a tab with nothing in it says so', (tester) async {
        await openInfo(tester, serving());
        await tester.tap(inInfo(find.text('Media, links and docs')));
        await tester.pumpAndSettle();
        for (final (tab, empty) in [
          ('Videos', 'No videos'),
          ('Docs', 'No documents'),
          ('Voice', 'No voice messages'),
          ('Links', 'No links'),
        ]) {
          await tester.tap(
            find.descendant(of: find.byType(TabBar), matching: find.text(tab)),
          );
          await tester.pumpAndSettle();
          expect(find.text(empty), findsOneWidget, reason: tab);
        }
      });

      testWidgets('a group in common opens its chat', (tester) async {
        await openInfo(tester, serving());
        await scrollTo(tester, inInfo(find.text('Kandy trip')));
        await tester.tap(inInfo(find.text('Kandy trip')));
        await tester.pumpAndSettle();
        expect(find.text('Leaving at six'), findsOneWidget);
      });

      testWidgets('long-pressing a photo, document or link in the media '
          'offers what WhatsApp does, and Share sends it with another app', (
        tester,
      ) async {
        final sharer = _FakeSharer();
        await openInfo(
          tester,
          withMedia(),
          overrides: [sharerProvider.overrideWithValue(sharer)],
        );
        await tester.longPress(
          inInfo(find.byKey(const ValueKey('media-photo'))),
        );
        await tester.pumpAndSettle();
        expect(offered(tester), [
          'Forward',
          'Share',
          'Add to status',
          'Show in chat',
        ]);
        await choose(tester, 'Share');
        expect(sharer.shared, ['/attachments/photo/beach.jpg (image/jpeg)']);

        await tester.tap(inInfo(find.text('Media, links and docs')));
        await tester.pumpAndSettle();
        await tester.longPress(find.byKey(const ValueKey('photo-photo')));
        await tester.pumpAndSettle();
        expect(offered(tester), contains('Add to status'));
        await tester.tapAt(const Offset(20, 20)); // away
        await tester.pumpAndSettle();

        await showTab(tester, 'Docs');
        await tester.longPress(find.byKey(const ValueKey('doc-doc')));
        await tester.pumpAndSettle();
        // A status is words or a photo.
        expect(offered(tester), ['Forward', 'Share', 'Show in chat']);
        await choose(tester, 'Share');
        expect(
          sharer.shared.last,
          '/attachments/doc/Invoice.pdf (application/pdf)',
        );

        await showTab(tester, 'Links');
        await tester.longPress(find.byKey(const ValueKey('link-link')));
        await tester.pumpAndSettle();
        expect(offered(tester), ['Forward', 'Share', 'Show in chat']);
        await choose(tester, 'Share');
        expect(sharer.shared.last, 'https://www.example.com/menu');
        expect(sharer.shared, hasLength(3));
        // Somewhere on the screen, for an iPad.
        for (final origin in sharer.origins) {
          expect(origin, isNotNull);
          expect(origin!.isEmpty, isFalse);
        }
      });

      testWidgets('"Add to status" posts the photo as the user\'s status, '
          'with a caption', (tester) async {
        final server = FakeStatusServer();
        final files = _FakeAttachments();
        await openInfo(
          tester,
          withMedia(),
          api: ApiClient(httpClient: server.client),
          attachments: files,
        );
        await tester.longPress(
          inInfo(find.byKey(const ValueKey('media-photo'))),
        );
        await tester.pumpAndSettle();
        await choose(tester, 'Add to status');
        expect(files.opened, contains('photo'));
        final preview = find.byType(MediaPreviewScreen);
        expect(preview, findsOneWidget);
        expect(find.text(statusNotice), findsOneWidget);
        await tester.enterText(
          find.descendant(of: preview, matching: find.byType(TextField)),
          'At the beach',
        );
        await tester.tap(find.byTooltip('Send'));
        await tester.pumpAndSettle();
        expect(server.posted, hasLength(1));
        expect(server.posted.single, contains('At the beach'));
        expect(server.posted.single, contains('PNG'));
        expect(find.text('Added to your status'), findsOneWidget);
        // Back where it was.
        expect(preview, findsNothing);
        expect(info, findsOneWidget);
      });

      testWidgets('"Show in chat" goes back to the chat, to that message; '
          '"Forward" forwards it', (tester) async {
        await openInfo(tester, withMedia());
        final doc = find.byKey(const ValueKey('doc'));
        await tester.longPress(
          inInfo(find.byKey(const ValueKey('media-photo'))),
        );
        await tester.pumpAndSettle();
        await choose(tester, 'Forward');
        final forward = tester.widget<ForwardScreen>(
          find.byType(ForwardScreen),
        );
        expect(forward.fromChatId, 'a');
        expect(forward.messages.map((m) => m.id), ['photo']);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(info, findsOneWidget);

        await tester.tap(inInfo(find.text('Media, links and docs')));
        await tester.pumpAndSettle();
        await showTab(tester, 'Docs');
        await tester.longPress(find.byKey(const ValueKey('doc-doc')));
        await tester.pumpAndSettle();
        await choose(tester, 'Show in chat');
        expect(find.byType(ChatMediaScreen), findsNothing);
        expect(info, findsNothing);
        expect(find.byType(ChatScreen), findsOneWidget);
        expect(doc.hitTestable(), findsOneWidget);
        expect(find.text('Message 29').hitTestable(), findsNothing);
      });

      testWidgets('a photo being looked at has the same, in its ⋮ menu', (
        tester,
      ) async {
        final sharer = _FakeSharer();
        await openInfo(
          tester,
          withMedia(),
          overrides: [sharerProvider.overrideWithValue(sharer)],
        );
        await tester.tap(inInfo(find.byKey(const ValueKey('media-photo'))));
        await tester.pumpAndSettle();
        expect(find.byType(PhotoGalleryScreen), findsOneWidget);
        Future<void> menu(String action) async {
          await tester.tap(find.byTooltip('More'));
          await tester.pumpAndSettle();
          await tester.tap(find.text(action));
          await tester.pumpAndSettle();
        }

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        for (final action in [
          'Forward',
          'Share',
          'Add to status',
          'Show in chat',
        ]) {
          expect(find.text(action), findsOneWidget, reason: action);
        }
        await tester.tapAt(const Offset(20, 400)); // away
        await tester.pumpAndSettle();

        await menu('Share');
        expect(sharer.shared, ['/attachments/photo/beach.jpg (image/jpeg)']);
        // From the ⋮, on an iPad.
        expect(
          sharer.origins.single!.center,
          tester.getCenter(find.byTooltip('More')),
        );
        await menu('Show in chat');
        expect(find.byType(PhotoGalleryScreen), findsNothing);
        expect(info, findsNothing);
        expect(
          find.byKey(const ValueKey('photo')).hitTestable(),
          findsOneWidget,
        );
      });

      testWidgets("not for a group: that's its group info", (tester) async {
        await _pumpApp(tester, chats: serving());
        await _login(tester);
        await tester.tap(find.text('Kandy trip'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Kandy trip'),
          ),
        );
        await tester.pumpAndSettle();
        expect(info, findsNothing);
      });
    },
  );

  testWidgets('group info has "Media, links and docs" too, with who sent '
      'each, and "Show in chat"', (tester) async {
    const nimali = User(id: '1', name: 'Nimali Perera');
    const kasun = User(id: '2', name: 'Kasun Silva');
    final chats = DummyChatRepository(DummyChatSource())
      ..serve(
        const Chat(
          id: 'c6',
          user: User(id: '6', name: 'Team Ballys'),
          isGroup: true,
          members: [ChatMember(nimali), ChatMember(kasun)],
        ),
        [
          Message(
            id: 'gdoc',
            text: '',
            time: DateTime.now().subtract(const Duration(minutes: 90)),
            isMe: false,
            senderId: kasun.id,
            cursor: 1,
            attachment: const MessageAttachment(
              kind: AttachmentKind.file,
              id: 'a-gdoc',
              url: '/uploads/gdoc',
              key: 'key',
              digest: 'digest',
              fileName: 'Rota.pdf',
              mime: 'application/pdf',
              size: 2048,
            ),
          ),
          for (var i = 0; i < 30; i++)
            Message(
              id: 'g$i',
              text: 'Message $i',
              time: DateTime.now().subtract(Duration(minutes: 60 - i)),
              isMe: false,
              senderId: nimali.id,
              cursor: i + 2,
            ),
        ],
      );
    await _pumpApp(
      tester,
      chats: chats,
      groups: _FakeGroups(chats),
      attachments: _FakeAttachments(),
    );
    await _login(tester);
    await tester.tap(find.text('Team Ballys').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team Ballys').last); // the header
    await tester.pumpAndSettle();
    final groupInfo = find.byType(GroupInfoScreen);
    final media = find.descendant(
      of: groupInfo,
      matching: find.text('Media, links and docs'),
    );
    await tester.scrollUntilVisible(
      media.hitTestable(),
      150,
      scrollable: find
          .descendant(of: groupInfo, matching: find.byType(Scrollable))
          .first,
    );
    await tester.tap(media);
    await tester.pumpAndSettle();
    final screen = find.byType(ChatMediaScreen);
    expect(
      find.descendant(of: screen, matching: find.text('Team Ballys')),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: find.byType(TabBar), matching: find.text('Docs')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Rota.pdf'), findsOneWidget);
    expect(find.textContaining('Kasun Silva · '), findsOneWidget);

    await tester.longPress(find.byKey(const ValueKey('doc-gdoc')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show in chat'));
    await tester.pumpAndSettle();
    expect(screen, findsNothing);
    expect(groupInfo, findsNothing);
    expect(find.byKey(const ValueKey('gdoc')).hitTestable(), findsOneWidget);
  });

  testWidgets("Settings shows the app's own version, as built", (tester) async {
    // What pubspec.yaml's "version: 1.3.2+23" builds.
    PackageInfo.setMockInitialValues(
      appName: 'ChatWBee',
      packageName: 'com.example.chatwbee',
      version: '1.3.2',
      buildNumber: '23',
      buildSignature: '',
    );
    await _pumpApp(tester);
    await _login(tester);
    await _openSettings(tester);
    final version = find.text('Version 1.3.2 (23)');
    await tester.scrollUntilVisible(
      version,
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(version, findsOneWidget);
    expect(find.text('Version 1.0.0'), findsNothing);
  });

  testWidgets('the keyboard goes when a chat is closed, also after searching '
      'the chat list', (tester) async {
    await _pumpApp(tester);
    await _login(tester);
    final search = find.widgetWithText(TextField, 'Search chats');
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.tap(find.text('Nimali Perera').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).last);
    await tester.enterText(find.byType(TextField).last, 'Hello');
    await tester.pump(); // the mic turns into send
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump(const Duration(milliseconds: 400)); // sent
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    final field = tester.widget<TextField>(search);
    expect(field.focusNode!.hasFocus, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a new chat with someone blocked is closed too', (tester) async {
    const nimal = User(id: '+94771234568', name: 'Nimal');
    final chats = DummyChatRepository(DummyChatSource());
    await _pumpApp(
      tester,
      chats: chats,
      overrides: [
        blocksRepositoryProvider.overrideWithValue(FakeBlocks(chats, [nimal])),
      ],
    );
    await _login(tester);
    // Not on the chat list, e.g. from Contacts.
    Navigator.of(tester.element(find.byType(ChatTile).first)).push(
      MaterialPageRoute<void>(
        builder: (_) => const ChatScreen(chatId: 'new', peer: nimal),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('You blocked Nimal.'), findsOneWidget);
    expect(find.byType(MessageInput), findsNothing);
  });

  testWidgets('someone who blocked the user: no picture, not even the one '
      'seen before; a message to them stays at one grey tick, with no error, '
      'and is asked about once a minute after its first two', (tester) async {
    const id = '+94770000031', name = 'Ruwan Jayasuriya';
    final chats = DummyChatRepository(DummyChatSource())
      ..serve(
        const Chat(
          id: 'r',
          user: User(id: id, name: name, photoUrl: 'https://example.com/r.jpg'),
        ),
        [
          Message(
            id: 'hi',
            text: 'Hi',
            time: DateTime.now().subtract(const Duration(hours: 1)),
            isMe: false,
            senderId: id,
            cursor: 1,
          ),
        ],
      );
    await _pumpApp(tester, chats: chats);
    await _login(tester);
    Finder tile() =>
        find.ancestor(of: find.text(name), matching: find.byType(ChatTile));
    Finder placeholder() =>
        find.descendant(of: tile(), matching: find.text('RJ'));
    expect(placeholder(), findsNothing); // the picture

    // Blocked by Ruwan: the server leaves it out (MOBILE_INTEGRATION §6).
    chats.serve(
      const Chat(
        id: 'r',
        user: User(id: id, name: name),
      ),
      chats.serverMessages('r'),
    );
    unawaited(_container(tester).read(chatsProvider.notifier).refresh());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(placeholder(), findsOneWidget);

    await tester.tap(tile());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Are you there?');
    await tester.pump(); // the mic turns into send
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump(const Duration(milliseconds: 400)); // sent
    await tester.pumpAndSettle();
    MessageStatus ticks() => tester
        .widget<StatusTicks>(
          find.descendant(
            of: find.ancestor(
              of: find.text('Are you there?'),
              matching: find.byType(MessageBubble),
            ),
            matching: find.byType(StatusTicks),
          ),
        )
        .status;
    expect(ticks(), MessageStatus.sent);

    int asked() => chats.statusesAsked.where((a) => a.$1 == 'r').length;
    // Every 5 seconds at first...
    var before = asked();
    await tester.pump(const Duration(seconds: 30));
    expect(asked() - before, greaterThanOrEqualTo(5));
    // ...then once a minute: it never arrives.
    await tester.pump(const Duration(seconds: 110));
    before = asked();
    await tester.pump(const Duration(minutes: 3));
    expect(asked() - before, inInclusiveRange(2, 3));
    expect(ticks(), MessageStatus.sent);
    expect(find.text('Not sent. Tap to try again.'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);

    // The chat list too.
    await tester.pageBack();
    await tester.pumpAndSettle();
    before = chats.listsAsked;
    await tester.pump(const Duration(minutes: 3));
    expect(chats.listsAsked - before, inInclusiveRange(2, 5));
  });

  group("the chat list's last message is the newest the user can see "
      '(MOBILE_INTEGRATION §7)', () {
    const ruwan = User(id: '+94770000031', name: 'Ruwan Jayasuriya');
    const kasun = User(id: '+94770000032', name: 'Kasun Silva');
    Message said(String id, String text, int minutesAgo, {User? by}) => Message(
      id: id,
      text: text,
      time: DateTime.now().subtract(Duration(minutes: minutesAgo)),
      isMe: by == null,
      senderId: by?.id ?? 'me',
      senderName: by?.name,
      cursor: 100 - minutesAgo,
      status: MessageStatus.read,
    );
    Finder tile(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(ChatTile));
    Finder inTile(String name, String text) =>
        find.descendant(of: tile(name), matching: find.textContaining(text));
    // While the chat is open: going back from it asks for the list again.
    String? lastIn(WidgetTester tester, String chatId) => _container(tester)
        .read(chatsProvider)
        .value
        ?.firstWhere((chat) => chat.id == chatId)
        .lastMessage
        ?.text;

    testWidgets('deleted for me, the newest goes from the list too, which '
        'shows the one before it', (tester) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'r', user: ruwan), [
          said('a', 'See you at six', 20, by: ruwan),
          said('b', 'Wrong chat, sorry', 10),
        ]);
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      expect(inTile(ruwan.name, 'Wrong chat'), findsOneWidget);

      await tester.tap(tile(ruwan.name));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Wrong chat, sorry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('delete-selected')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pump(const Duration(milliseconds: 400)); // the list
      await tester.pumpAndSettle();
      expect(lastIn(tester, 'r'), 'See you at six');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inTile(ruwan.name, 'Wrong chat'), findsNothing);
      expect(inTile(ruwan.name, 'See you at six'), findsOneWidget);
    });

    testWidgets("in a group, one from someone the user blocked isn't it, "
        'also when it comes while the group is open', (tester) async {
      const team = User(id: 'team', name: 'Kandy trip');
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'team', user: team, isGroup: true), [
          said('a', 'Meeting at ten', 20, by: ruwan),
        ])
        ..blocked.add(kasun.id);
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(tile(team.name));
      await tester.pumpAndSettle();

      // Groups aren't affected: it shows in the chat.
      chats.receive('team', said('k', 'Buy my phone', 1, by: kasun));
      await tester.pump(const Duration(seconds: 5)); // caught up
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Buy my phone'), findsOneWidget);
      expect(lastIn(tester, 'team'), 'Meeting at ten');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inTile(team.name, 'Buy my phone'), findsNothing);
      expect(inTile(team.name, 'Meeting at ten'), findsOneWidget);

      // Someone else's is.
      await tester.tap(tile(team.name));
      await tester.pumpAndSettle();
      chats.receive('team', said('r', 'Room 4', 0, by: ruwan));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(lastIn(tester, 'team'), 'Room 4');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inTile(team.name, 'Room 4'), findsOneWidget);
    });
  });

  testWidgets('the chat list shows the formatting of what was written', (
    tester,
  ) async {
    const kasun = User(id: '2', name: 'Kasun *K* Silva');
    Message said(String text, {MessageKind kind = MessageKind.text}) => Message(
      id: 'm1',
      text: text,
      time: DateTime(2026, 12, 16),
      isMe: false,
      kind: kind,
      senderId: kasun.id,
      senderName: kasun.name,
    );
    Future<void> show(Chat chat) => tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: ChatTile(chat: chat, onTap: () {}, myId: 'me'),
          ),
        ),
      ),
    );
    // The pieces of the line that look different from the rest of it.
    Map<String, TextStyle> styled(String line) {
      final text = tester.widget<Text>(find.text(line));
      final pieces = <String, TextStyle>{};
      text.textSpan!.visitChildren((span) {
        if (span is TextSpan && span.text != null && span.style != null) {
          pieces[span.text!] = span.style!;
        }
        return true;
      });
      return pieces;
    }

    Chat group(Message last) =>
        Chat(id: 'g1', user: kasun, isGroup: true, lastMessage: last);
    await show(group(said('Come *now*, _please_')));
    // Only in what was written: the name is as it is.
    final line = styled('Kasun *K* Silva: Come now, please');
    expect(line.keys, ['now', 'please']);
    expect(line['now']!.fontWeight, FontWeight.w700);
    expect(line['please']!.fontStyle, FontStyle.italic);

    // An event's line isn't something anyone wrote.
    const renamed = 'Kasun renamed the group to *Team*';
    await show(group(said(renamed, kind: MessageKind.system)));
    expect(styled(renamed), isEmpty);

    await show(
      Chat(
        id: 'c2',
        user: kasun,
        lastMessage: said('Hello'),
        lastReaction: LastReaction(
          userId: 'me',
          emoji: '👍',
          message: said('~Old~ plan'),
        ),
      ),
    );
    final reacted = styled('You reacted 👍 to "Old plan"');
    expect(reacted.keys, ['Old']);
    expect(reacted['Old']!.decoration, TextDecoration.lineThrough);
  });

  testWidgets('the chat list shows a reaction newer than the last message', (
    tester,
  ) async {
    final push = FakePushService();
    final chats = DummyChatRepository(DummyChatSource(), myId: '+94771234567');
    await _pumpApp(tester, chats: chats, push: push);
    await _login(tester);
    const last = 'Machan, match eka balanna enawada?';
    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    expect(find.text(last), findsOneWidget);

    // Someone else's, as its push comes.
    chats.reactedTo('c6', 'm8', '2', '😂');
    push.arrive({
      'msg_type': '11',
      'action': 'message_reaction',
      'chatId': 'c6',
      'messageId': 'm8',
      'silent': 'true',
    });
    await settle();
    final group = tester
        .widgetList<ChatTile>(find.byType(ChatTile))
        .firstWhere((tile) => tile.chat.id == 'c6');
    expect(group.chat.lastReaction?.emoji, '😂');

    // The user's own, from the chat.
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    await tester.longPress(find.text(last));
    await tester.pumpAndSettle();
    await tester.tap(find.text('👍'));
    await settle();
    await tester.pageBack();
    await settle();
    expect(find.text('You reacted 👍 to "$last"'), findsOneWidget);
    expect(find.text(last), findsNothing);

    // Until there's a newer message.
    await tester.tap(find.text('Kasun Silva').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Enawa!');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await settle();
    await tester.pageBack();
    await settle();
    expect(find.text('Enawa!'), findsOneWidget);
    expect(find.textContaining('You reacted'), findsNothing);
  });

  testWidgets('the ChatWBee chat is read-only, and follows what its admins '
      'change and delete', (tester) async {
    final push = FakePushService();
    final chats = DummyChatRepository(DummyChatSource());
    final chat = Chat(
      id: 'bee',
      user: const User(id: 'bee', name: 'ChatWBee', photoAsset: chatWBeeLogo),
      isGroup: true,
      isSystem: true,
      adminOnlyMessaging: true,
      unreadCount: 2,
      members: const [ChatMember(User(id: 'me', name: 'Me'))],
    );
    Message said(String id, int cursor, String text, {String? event}) =>
        Message(
          id: id,
          text: text,
          time: DateTime.now().subtract(Duration(minutes: 9 - cursor)),
          isMe: false,
          kind: MessageKind.system,
          systemEvent: event ?? 'admin_message',
          cursor: cursor,
          senderId: 'system',
          senderName: 'ChatWBee',
        );
    final welcome = said('w', 1, 'Welcome to *ChatWBee*!', event: 'welcome');
    chats.serve(chat, [welcome, said('a', 2, 'We are closed on Friday')]);
    await _pumpApp(tester, chats: chats, push: push);
    await _login(tester);
    Finder tile(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(ChatTile));
    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    // In the list: the app's logo, and the message without a sender.
    expect(find.text('We are closed on Friday'), findsOneWidget);
    final avatar = tester.widget<Avatar>(
      find.descendant(of: tile('ChatWBee'), matching: find.byType(Avatar)),
    );
    expect(avatar.user.photoAsset, chatWBeeLogo);

    // Not a group to the user, nor someone to block.
    await _showChats(tester, ChatFilter.groups);
    expect(tile('Team Ballys'), findsOneWidget);
    expect(tile('ChatWBee'), findsNothing);
    await _showChats(tester, ChatFilter.all);
    await tester.longPress(tile('ChatWBee'));
    await tester.pumpAndSettle();
    for (final action in ['Mute notifications', 'Hide chat', 'Delete chat']) {
      expect(find.text(action), findsOneWidget);
    }
    expect(find.text('Exit group'), findsNothing);
    expect(find.text('Block'), findsNothing);
    await tester.tapAt(const Offset(20, 20)); // close the sheet
    await tester.pumpAndSettle();

    // Open: ordinary bubbles, and no way to write or call.
    await tester.tap(tile('ChatWBee'));
    await tester.pumpAndSettle();
    expect(chats.read['bee'], ['w', 'a']);
    expect(find.text('Welcome to ChatWBee!', findRichText: true), findsOne);
    expect(find.byType(SwipeToReply), findsNWidgets(2));
    expect(find.text('Messages from the ChatWBee team'), findsOneWidget);
    expect(find.text('Only ChatWBee can send messages here.'), findsOneWidget);
    expect(find.byType(MessageInput), findsNothing);
    expect(find.byTooltip('Voice call'), findsNothing);
    expect(find.byTooltip('Video call'), findsNothing);
    await tester.tap(find.text('ChatWBee').last);
    await tester.pumpAndSettle();
    expect(find.byType(GroupInfoScreen), findsNothing);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Mute notifications'), findsOneWidget);
    expect(find.text('Delete chat'), findsOneWidget);
    expect(find.text('Exit group'), findsNothing);
    expect(find.text('Block'), findsNothing);
    await tester.tapAt(const Offset(20, 300)); // close the menu
    await tester.pumpAndSettle();

    // A message can only be copied.
    await tester.longPress(find.text('We are closed on Friday'));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    for (final action in ['Reply', 'Forward', 'Delete', '👍']) {
      expect(find.text(action), findsNothing);
    }
    await tester.tapAt(const Offset(5, 5)); // close the menu
    await tester.pumpAndSettle();

    // An admin changes one message, then deletes the other.
    final changed = said('a', 2, 'We are open on Friday');
    chats.serve(chat, [welcome, changed]);
    push.arrive({
      'msg_type': '11',
      'action': 'message_edited',
      'chatId': 'bee',
      'messageId': 'a',
      'silent': 'true',
    });
    await settle();
    expect(find.text('We are open on Friday'), findsOneWidget);
    expect(find.text('We are closed on Friday'), findsNothing);

    // Even when the push doesn't say which.
    chats.serve(chat, [changed]);
    push.arrive({
      'msg_type': '11',
      'action': 'message_deleted',
      'chatId': 'bee',
      'silent': 'true',
    });
    await settle();
    expect(find.text('Welcome to ChatWBee!', findRichText: true), findsNothing);
    expect(find.text('We are open on Friday'), findsOneWidget);

    // The last one goes too.
    chats.serve(chat, const []);
    push.arrive({
      'msg_type': '11',
      'action': 'message_deleted',
      'chatId': 'bee',
      'messageId': 'a',
      'silent': 'true',
    });
    await settle();
    expect(find.text('We are open on Friday'), findsNothing);
    expect(
      find.text('Messages from the ChatWBee team will show here.'),
      findsOneWidget,
    );

    // Deleting it works as in a one-to-one chat.
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete chat'));
    await settle();
    expect(chats.deleted.single.$1, 'bee');
    expect(find.byType(ChatScreen), findsNothing);
    expect(tile('ChatWBee'), findsNothing);
  });

  testWidgets('the chat list shows all chats, the unread ones or groups', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _login(tester);
    List<String> listed() => [
      for (final tile in tester.widgetList<ChatTile>(find.byType(ChatTile)))
        tile.chat.user.name,
    ];
    expect(listed(), containsAll(['Nimali Perera', 'Team Ballys']));
    expect(listed().length, greaterThan(3));

    // Two chats have unread messages.
    await tester.tap(find.text('Unread 2'));
    await tester.pumpAndSettle();
    expect(listed(), unorderedEquals(['Nimali Perera', 'Kasun Silva']));

    await _showChats(tester, ChatFilter.groups);
    expect(listed(), ['Team Ballys']);

    // Read one: one left.
    await _showChats(tester, ChatFilter.unread);
    await tester.tap(find.text('Kasun Silva'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(listed(), ['Nimali Perera']);
    expect(find.text('Unread 1'), findsOneWidget);

    // Searching stays within the chip.
    await tester.enterText(find.byType(TextField), 'Kasun');
    await tester.pumpAndSettle();
    expect(listed(), isEmpty);
    expect(find.text('No chats found'), findsOneWidget);
    await tester.tap(find.text('Clear search'));
    await tester.pumpAndSettle();

    await _showChats(tester, ChatFilter.all);
    expect(listed(), contains('Kasun Silva'));
  });

  testWidgets('with no unread chats, the chip says so and leads back', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _login(tester);
    for (final name in ['Nimali Perera', 'Kasun Silva']) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Unread'));
    await tester.pumpAndSettle();
    expect(find.text('No unread chats'), findsOneWidget);
    await tester.tap(find.text('View all chats'));
    await tester.pumpAndSettle();
    expect(find.text('Nimali Perera'), findsOneWidget);
  });

  group("a call's key", () {
    Finder tile() => find.ancestor(
      of: find.text('Kasun Silva'),
      matching: find.byType(ChatTile),
    );

    testWidgets("isn't shown in the chat, and counts as read there", (
      tester,
    ) async {
      final chats = DummyChatRepository(DummyChatSource());
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(tile());
      await tester.pumpAndSettle();
      final bubbles = tester.widgetList(find.byType(MessageBubble)).length;
      final key = chats.callKeyCame('c2', 'call-9');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(chats.read['c2'], contains(key.id));
      expect(find.byType(MessageBubble), findsNWidgets(bubbles));
      expect(find.text(CallKey.text), findsNothing);

      // On the list, until the call's own line comes.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: tile(), matching: find.text(CallKey.preview)),
        findsOneWidget,
      );
    });

    testWidgets("isn't pinned over the chat or listed as starred", (
      tester,
    ) async {
      final chats = DummyChatRepository(DummyChatSource());
      final key = chats.callKeyCame('c2', 'call-9');
      chats
        ..pinned['c2'] = [key.id]
        ..starred['c2'] = [key.id];
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(tile());
      await tester.pumpAndSettle();
      expect(find.byType(PinnedBar), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Starred messages'));
      await tester.pumpAndSettle();
      expect(find.byType(StarredMessagesScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(StarredMessagesScreen),
          matching: find.text(CallKey.preview),
        ),
        findsNothing,
      );
      expect(find.text(CallKey.text), findsNothing);
      expect(find.byType(MessageBubble), findsNothing);
    });

    testWidgets('makes no notification, and no unread message', (tester) async {
      final chats = DummyChatRepository(DummyChatSource());
      final push = FakePushService();
      final notifications = FakeMessageNotifications();
      await _pumpApp(
        tester,
        chats: chats,
        push: push,
        notifications: notifications,
      );
      await _login(tester);
      // Without its envelope, so it's read from the server.
      void arrive(String messageId) => push.arrive({
        'msg_type': '11',
        'action': 'new_message',
        'chatId': 'c2',
        'messageId': messageId,
        'senderId': '2',
        'senderName': 'Kasun Silva',
      });
      final key = chats.callKeyCame('c2', 'call-9');
      arrive(key.id);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(notifications.shown, isEmpty);
      expect(chats.read['c2'], [key.id]);

      // Any other message still does.
      arrive('m9');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(notifications.shown, hasLength(1));
    });

    testWidgets('once it is there, the call says it is encrypted', (
      tester,
    ) async {
      final chats = DummyChatRepository(DummyChatSource());
      final rooms = <FakeCallMedia>[];
      await _pumpApp(
        tester,
        chats: chats,
        calls: FakeCallsRepository(),
        rooms: rooms,
      );
      await _login(tester);
      await tester.tap(tile());
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Voice call'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(CallScreen),
          matching: find.text('End-to-end encrypted'),
        ),
        findsOneWidget,
      );
      expect(chats.callKeysSent.single.$1, 'c2');
      expect(rooms.single.key, chats.callKeysSent.single.$2.secret);
      await tester.tap(find.byIcon(Icons.call_end_rounded));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    });
  });

  group('ticks', () {
    const sunil = User(id: '99', name: 'Sunil Alwis');
    Message said(
      String id,
      int cursor, {
      bool isMe = true,
      MessageStatus status = MessageStatus.sent,
      MessageKind kind = MessageKind.text,
    }) => Message(
      id: id,
      text: 'Message $id',
      // Just sent: asked about every few seconds (TickPacing).
      time: DateTime.now().subtract(Duration(seconds: 100 - cursor)),
      isMe: isMe,
      senderId: isMe ? 'me' : sunil.id,
      cursor: cursor,
      status: status,
      kind: kind,
    );
    DummyChatRepository serving(List<Message> messages) =>
        DummyChatRepository(DummyChatSource())
          ..serve(const Chat(id: 'k', user: sunil), messages);
    Finder tile() => find.ancestor(
      of: find.text('Message c'),
      matching: find.byType(ChatTile),
    );
    Iterable<MessageStatus> shown(WidgetTester tester, [Finder? within]) => [
      for (final ticks in tester.widgetList<StatusTicks>(
        within == null
            ? find.byType(StatusTicks)
            : find.descendant(of: within, matching: find.byType(StatusTicks)),
      ))
        ticks.status,
    ];
    Future<void> wait(WidgetTester tester, int seconds) async {
      await tester.pump(Duration(seconds: seconds));
      await tester.pump(const Duration(milliseconds: 400)); // answered
      await tester.pumpAndSettle();
    }

    testWidgets('an open chat asks until its messages are delivered, and '
        'shows when they are read', (tester) async {
      final chats = serving([
        said('a', 10, status: MessageStatus.read),
        said('b', 20),
        said('x', 25, kind: MessageKind.deleted),
        said('c', 30),
      ]);
      final push = FakePushService();
      await _pumpApp(tester, chats: chats, push: push);
      await _login(tester);
      await tester.tap(tile());
      await tester.pumpAndSettle();
      // None on the deleted one.
      expect(find.text('Message x'), findsOneWidget);
      expect(
        shown(tester),
        unorderedEquals([
          MessageStatus.read,
          MessageStatus.sent,
          MessageStatus.sent,
        ]),
      );

      // From the first one that isn't delivered.
      await wait(tester, 5);
      expect(chats.statusesAsked.toSet(), {('k', 19)});
      chats.reached('k', MessageStatus.delivered);
      await wait(tester, 5);
      expect(
        shown(tester),
        unorderedEquals([
          MessageStatus.read,
          MessageStatus.delivered,
          MessageStatus.delivered,
        ]),
      );

      // Nothing to ask for any more.
      final asked = chats.statusesAsked.length;
      await wait(tester, 20);
      expect(chats.statusesAsked, hasLength(asked));

      // That they were read, a push says.
      chats.reached('k', MessageStatus.read);
      push.arrive({
        'msg_type': '11',
        'action': 'messages_read',
        'chatId': 'k',
        'silent': 'true',
      });
      await wait(tester, 1);
      expect(shown(tester), everyElement(MessageStatus.read));
      expect(shown(tester), hasLength(3));
    });

    testWidgets('the chat list asks while a last message is not delivered', (
      tester,
    ) async {
      final chats = serving([said('c', 30)]);
      // The one other chat whose last message is still on its way.
      chats.reached('c5', MessageStatus.delivered);
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      expect(shown(tester, tile()), [MessageStatus.sent]);
      chats.reached('k', MessageStatus.delivered);
      await wait(tester, 10);
      expect(shown(tester, tile()), [MessageStatus.delivered]);

      // Not once they all are, nor on another tab.
      var asked = chats.listsAsked;
      await wait(tester, 30);
      expect(chats.listsAsked, asked);
      chats.serve(const Chat(id: 'k', user: sunil), [said('c', 30)]);
      unawaited(_container(tester).read(chatsProvider.notifier).refresh());
      await wait(tester, 1);
      expect(shown(tester, tile()), [MessageStatus.sent]);
      await tester.tap(find.text('Calls'));
      await tester.pumpAndSettle();
      asked = chats.listsAsked;
      await wait(tester, 30);
      expect(chats.listsAsked, asked);
      await tester.tap(find.text('Chats'));
      await tester.pumpAndSettle();
      await wait(tester, 10);
      expect(chats.listsAsked, greaterThan(asked));
    });

    testWidgets('messages that come while the app is in the background are '
        'read only once it is back', (tester) async {
      final chats = serving([said('c', 30, isMe: false)]);
      final auth = await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(tile());
      await tester.pumpAndSettle();
      expect(chats.read['k'], ['c']);

      // Reading a PDF in another app, which doesn't lock this one.
      await _container(
        tester,
      ).read(authProvider.notifier).keepUnlockedWhileAway(() async => true);
      for (final state in [
        AppLifecycleState.resumed,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      chats.receive('k', said('d', 40, isMe: false));
      await tester.pump(const Duration(seconds: 30));
      expect(chats.read['k'], ['c']);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await wait(tester, 1);
      expect(auth.locks, 0);
      expect(find.text('Message d'), findsOneWidget);
      expect(chats.read['k'], ['c', 'd']);
    });
  });

  group('shared from other apps, as on WhatsApp', () {
    SharedInBatch shared({
      List<SharedInFile> files = const [],
      String text = '',
      int tooBig = 0,
    }) => SharedInBatch(
      files: files,
      text: text,
      tooBig: tooBig,
      at: clock.now(),
    );

    final previews = PagePreviews(
      client: MockClient(
        (request) async => http.Response(
          '<html><head>'
          '<meta property="og:title" content="Ballys menu">'
          '</head></html>',
          200,
          headers: {'content-type': 'text/html'},
        ),
      ),
    );

    Future<(_FakeSharedInbox, DummyChatRepository, _FakeAttachments)> open(
      WidgetTester tester, {
      SharedInBatch? waiting,
    }) async {
      final inbox = _FakeSharedInbox(waiting);
      final chats = DummyChatRepository(DummyChatSource());
      final files = _FakeAttachments();
      await _pumpApp(
        tester,
        chats: chats,
        attachments: files,
        overrides: [
          sharedInboxProvider.overrideWithValue(inbox),
          pagePreviewsProvider.overrideWithValue(previews),
        ],
      );
      await _login(tester);
      return (inbox, chats, files);
    }

    Future<void> tap(WidgetTester tester, Finder what) async {
      await tester.tap(what);
      await tester.pumpAndSettle();
    }

    final picker = find.byType(ShareToScreen);
    final send = find.byKey(const ValueKey('share-send'));

    testWidgets('a link shared before signing in asks "Send to…" once in; '
        'one chat opens with it sent, with its preview', (tester) async {
      const link = 'Our menu https://www.ballys.lk/menu';
      final batch = shared(text: link);
      final (inbox, chats, _) = await open(tester, waiting: batch);
      expect(picker, findsOneWidget);
      expect(find.text('Send to…'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('shared-summary')),
          matching: find.text(link),
        ),
        findsOneWidget,
      );
      // Nothing to send to yet.
      expect(send, findsNothing);
      await tap(tester, find.byKey(const ValueKey('share-to-c3')));
      expect(find.text('1 selected'), findsOneWidget);
      await tap(tester, send);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(picker, findsNothing);
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).chatId, 'c3');
      final sent = chats.serverMessages('c3').last;
      expect(sent.text, link);
      expect(sent.link?.title, 'Ballys menu');
      expect(inbox.discarded, [batch]);
      // Back to the chats, as from any chat.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ChatTile), findsWidgets);
    });

    testWidgets('photos and a file to two chats: captioned first, sent '
        "without opening them, so they aren't read", (tester) async {
      final batch = shared(
        files: [
          (path: '/s/a.jpg', name: 'a.jpg', mime: 'image/jpeg', size: 10),
          (path: '/s/b.png', name: 'b.png', mime: 'image/png', size: 10),
          (
            path: '/s/Invoice.pdf',
            name: 'Invoice.pdf',
            mime: 'application/pdf',
            size: 10,
          ),
        ],
        tooBig: 1,
      );
      final (inbox, chats, files) = await open(tester, waiting: batch);
      expect(
        find.text("Files can be up to 25 MB. 1 wasn't added."),
        findsOneWidget,
      );
      expect(find.text('2 photos, 1 file'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('share-to-c1')));
      await tap(tester, find.byKey(const ValueKey('share-to-c2')));
      expect(find.text('Nimali Perera, Kasun Silva'), findsOneWidget);
      await tap(tester, send);

      final preview = find.byType(MediaPreviewScreen);
      expect(preview, findsOneWidget);
      expect(find.text('To Nimali Perera, Kasun Silva'), findsOneWidget);
      await tester.enterText(
        find.descendant(of: preview, matching: find.byType(TextField)),
        'From the beach',
      );
      await tap(
        tester,
        find.descendant(of: preview, matching: find.byTooltip('Send')),
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(picker, findsNothing);
      expect(find.byType(ChatScreen), findsNothing);
      expect(find.text('Sent to 2 chats.'), findsOneWidget);
      final albums = <String?>{};
      for (final chatId in ['c1', 'c2']) {
        final [photoA, photoB, pdf] = chats
            .serverMessages(chatId)
            .reversed
            .take(3)
            .toList()
            .reversed
            .toList();
        albums.add(photoA.albumId);
        expect(photoA.attachment?.fileName, 'a.jpg');
        expect(photoA.text, 'From the beach');
        expect(photoB.attachment?.fileName, 'b.png');
        expect(photoA.albumId, isNotNull);
        expect(photoB.albumId, photoA.albumId);
        expect(pdf.attachment?.fileName, 'Invoice.pdf');
        expect(pdf.attachment?.mime, 'application/pdf');
        expect(pdf.albumId, isNull);
      }
      // Each chat's own album.
      expect(albums, hasLength(2));
      expect(files.kept, hasLength(6));
      // Not opened, so their unread messages stay unread.
      expect(chats.read['c1'], isNull);
      expect(chats.read['c2'], isNull);
      expect(inbox.discarded, [batch]);
    });

    testWidgets('a share while in a chat asks over it; going back sends '
        'nothing and lets go of it', (tester) async {
      final (inbox, chats, _) = await open(tester);
      expect(picker, findsNothing);
      await tap(tester, find.text('Dilini Fernando'));
      expect(find.byType(ChatScreen), findsOneWidget);
      final before = chats.given.length;

      final batch = shared(text: 'Hello there');
      inbox.arrive(batch);
      await tester.pumpAndSettle();
      expect(picker, findsOneWidget);
      expect(find.byType(ChatScreen), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(picker, findsNothing);
      expect(chats.given, hasLength(before));
      expect(inbox.discarded, [batch]);
    });
  });

  group('sharing with other apps, as on WhatsApp', () {
    const amali = User(id: '+94770000071', name: 'Amali Fernando');
    MessageAttachment file(String id, AttachmentKind kind, String mime) =>
        MessageAttachment(
          kind: kind,
          id: 'a-$id',
          url: '/uploads/$id',
          key: 'key',
          digest: 'digest',
          fileName: kind == AttachmentKind.video ? '$id.mp4' : '$id.jpg',
          mime: mime,
          size: 1000,
        );
    DummyChatRepository serving() {
      var n = 0;
      Message said(
        String id, {
        String text = '',
        MessageAttachment? attachment,
        MessageKind kind = MessageKind.text,
        ViewOnce? viewOnce,
      }) => Message(
        id: id,
        text: text,
        time: DateTime.now().subtract(Duration(minutes: 30 - ++n)),
        isMe: false,
        senderId: amali.id,
        cursor: n,
        attachment: attachment,
        kind: kind,
        viewOnce: viewOnce,
      );
      return DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'a', user: amali), [
          said(
            'p1',
            text: 'The beach',
            attachment: file('p1', AttachmentKind.image, 'image/jpeg'),
          ),
          said('p2', attachment: file('p2', AttachmentKind.image, 'image/png')),
          said(
            'once',
            text: '📷 Photo',
            kind: MessageKind.viewOnce,
            viewOnce: const ViewOnce(kind: AttachmentKind.image),
          ),
          said('gone', text: Message.deletedText, kind: MessageKind.deleted),
          said('t1', text: 'See you at *six*'),
        ]);
    }

    Finder said(String text) => find.descendant(
      of: find.byType(MessageBubble),
      matching: find.textContaining(text, findRichText: true),
    );
    final menuShare = find.descendant(
      of: find.byType(Material),
      matching: find.text('Share'),
    );

    Future<_FakeSharer> open(WidgetTester tester) async {
      final sharer = _FakeSharer();
      await _pumpApp(
        tester,
        chats: serving(),
        attachments: _FakeAttachments(),
        overrides: [sharerProvider.overrideWithValue(sharer)],
      );
      await _login(tester);
      await tester.tap(find.text(amali.name));
      await tester.pumpAndSettle();
      return sharer;
    }

    Future<void> longPress(WidgetTester tester, Finder what) async {
      await tester.longPress(what);
      await tester.pumpAndSettle();
    }

    Future<void> away(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('message-menu-dim')));
      await tester.pumpAndSettle();
    }

    testWidgets("a message's menu shares its photo or its words; not a view "
        'once or a deleted one', (tester) async {
      final sharer = await open(tester);
      await longPress(tester, find.byKey(const ValueKey('file-p1')));
      await tester.tap(menuShare);
      await tester.pumpAndSettle();
      // The photo alone, as WhatsApp shares it.
      expect(sharer.shared, ['/attachments/p1/p1.jpg (image/jpeg)']);
      expect(sharer.origins.single, isNotNull);

      await longPress(tester, said('See you at'));
      await tester.tap(menuShare);
      await tester.pumpAndSettle();
      expect(sharer.shared.last, 'See you at *six*');

      for (final which in [
        find.byKey(const ValueKey('view-once-once')),
        said('This message was deleted'),
      ]) {
        await longPress(tester, which);
        expect(menuShare, findsNothing);
        await away(tester);
      }
      expect(sharer.shared, hasLength(2));
    });

    testWidgets('chosen together, they go together; not with a deleted one', (
      tester,
    ) async {
      final sharer = await open(tester);
      await longPress(tester, find.byKey(const ValueKey('file-p1')));
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      final share = find.byKey(const ValueKey('share-selected'));
      expect(share, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tick-p2')));
      await tester.tap(find.byKey(const ValueKey('tick-t1')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('selected-count'))).data,
        '3 selected',
      );

      // A deleted one can't go anywhere: no Share while it's chosen.
      await tester.tap(find.byKey(const ValueKey('tick-gone')));
      await tester.pumpAndSettle();
      expect(share, findsNothing);
      await tester.tap(find.byKey(const ValueKey('tick-gone')));
      await tester.pumpAndSettle();

      await tester.tap(share);
      await tester.pumpAndSettle();
      expect(sharer.shared, [
        '/attachments/p1/p1.jpg (image/jpeg) + '
            '/attachments/p2/p2.jpg (image/png) + See you at *six*',
      ]);
      // Done choosing, as on WhatsApp.
      expect(find.byKey(const ValueKey('selection-bar')), findsNothing);
    });

    testWidgets('a video playing can be shared', (tester) async {
      final sharer = _FakeSharer();
      await _pumpApp(
        tester,
        overrides: [sharerProvider.overrideWithValue(sharer)],
      );
      await _login(tester);
      Navigator.of(tester.element(find.byType(ChatTile).first)).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerScreen(
            file: File('/attachments/v1/v1.mp4'),
            mime: 'video/mp4',
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const ValueKey('share-video')));
      await tester.pump();
      expect(sharer.shared, ['/attachments/v1/v1.mp4 (video/mp4)']);
      await tester.pageBack();
      await tester.pumpAndSettle();
    });
  });

  group('disappearing messages (MOBILE_INTEGRATION §7)', () {
    const amali = User(id: '+94770000061', name: 'Amali Fernando');
    final timer = find.byKey(const ValueKey('disappearing-timer'));
    Finder tileOf(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(ChatTile));
    Finder said(String text) => find.textContaining(text, findRichText: true);

    testWidgets('a message goes when its time comes, without waiting for '
        'the server: from the chat, from the list, and from this phone', (
      tester,
    ) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'a', user: amali, disappearingSeconds: 86400), [
          Message(
            id: 'old',
            text: 'From before the timer',
            time: DateTime.now().subtract(const Duration(hours: 3)),
            isMe: false,
            senderId: amali.id,
            cursor: 1,
          ),
          Message(
            id: 'soon',
            text: 'Gone in ten minutes',
            time: DateTime.now().subtract(const Duration(hours: 1)),
            isMe: false,
            senderId: amali.id,
            cursor: 2,
            expiresAt: clock.now().add(const Duration(minutes: 10)),
          ),
        ]);
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      // The timer by its name, and no other chat's.
      expect(timer, findsOneWidget);
      expect(
        find.descendant(of: tileOf(amali.name), matching: timer),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: tileOf(amali.name),
          matching: said('Gone in ten minutes'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text(amali.name));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(AppBar), matching: timer),
        findsOneWidget,
      );
      expect(said('Gone in ten minutes'), findsOneWidget);
      expect(said('From before the timer'), findsOneWidget);

      await tester.pump(const Duration(minutes: 10));
      await tester.pump();
      expect(said('Gone in ten minutes'), findsNothing);
      expect(said('From before the timer'), findsOneWidget);
      expect(chats.forgotten, ['soon']);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: tileOf(amali.name),
          matching: said('Gone in ten minutes'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: tileOf(amali.name),
          matching: said('From before the timer'),
        ),
        findsOneWidget,
      );
    });

    testWidgets("on the chat list, a last message goes at once, with its "
        'notification', (tester) async {
      final expiresAt = clock.now().add(const Duration(minutes: 1));
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'a', user: amali, disappearingSeconds: 86400), [
          Message(
            id: 'soon',
            text: 'Gone in a minute',
            time: DateTime.now(),
            isMe: false,
            senderId: amali.id,
            cursor: 1,
            expiresAt: expiresAt,
          ),
        ]);
      final notifications = FakeMessageNotifications();
      await _pumpApp(tester, chats: chats, notifications: notifications);
      await _login(tester);
      expect(said('Gone in a minute'), findsOneWidget);
      final asked = chats.listsAsked;

      // Just then: before the server could answer.
      await tester.pump(expiresAt.difference(clock.now()));
      expect(said('Gone in a minute'), findsNothing);
      expect(notifications.forgotten, ['a soon']);
      // And the server says what's last now.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(chats.listsAsked, greaterThan(asked));
      expect(find.text(amali.name), findsOneWidget);
    });

    testWidgets('turned on from Contact info: the server is asked, its line '
        'shows, and messages sent then disappear too', (tester) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'a', user: amali), [
          Message(
            id: 'hi',
            text: 'Hi',
            time: DateTime.now().subtract(const Duration(minutes: 9)),
            isMe: false,
            senderId: amali.id,
            cursor: 1,
          ),
        ]);
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      expect(timer, findsNothing);
      await tester.tap(find.text(amali.name));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text(amali.name),
        ),
      );
      await tester.pumpAndSettle();
      final tile = find.byKey(const ValueKey('disappearing-messages'));
      await tester.scrollUntilVisible(
        tile.hitTestable(),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      expect(
        find.descendant(of: tile, matching: find.text('Off')),
        findsOneWidget,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.byType(DisappearingMessagesScreen), findsOneWidget);
      expect(said('Anyone in the chat can change this.'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('timer-24h')));
      await tester.pump();
      // Busy until the server agrees.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpAndSettle();
      expect(chats.timersSet, [('a', Disappearing.day)]);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        tester
            .widget<RadioGroup<Disappearing>>(
              find.byType(RadioGroup<Disappearing>),
            )
            .groupValue,
        Disappearing.day,
      );

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: tile, matching: find.text('24 hours')),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(said('You turned on disappearing messages.'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(AppBar), matching: timer),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField), 'Timed');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
      final sent = chats.given.last;
      expect(sent.text, 'Timed');
      expect(
        sent.expiresAt!.difference(clock.now()).inMinutes,
        inInclusiveRange(24 * 60 - 1, 24 * 60),
      );
      expect(said('Timed'), findsOneWidget);
    });

    testWidgets('iOS: what the phone showed itself while the app was away '
        "goes after its chat's timer, once the chats are listed", (
      tester,
    ) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'a', user: amali, disappearingSeconds: 86400), [
          Message(
            id: 'hi',
            text: 'Hi',
            time: DateTime.now(),
            isMe: false,
            senderId: amali.id,
            cursor: 1,
          ),
        ]);
      DeliveredNotice shownAt(String id, String chatId, Duration ago) =>
          DeliveredNotice(
            id: id,
            action: 'new_message',
            chatId: chatId,
            messageId: id,
            sentAt: clock.now().subtract(ago),
          );
      final shown = _ShownByPhone([
        shownAt('late', 'a', const Duration(hours: 25)),
        shownAt('soon', 'a', const Duration(hours: 1)),
        // Kasun's chat has no timer.
        shownAt('stays', 'c2', const Duration(days: 3)),
      ]);
      await _pumpApp(
        tester,
        chats: chats,
        overrides: [deliveredNotificationsProvider.overrideWithValue(shown)],
      );
      // Before the chats are listed, the timers aren't known.
      expect(shown.removed, isEmpty);
      await _login(tester);
      expect(shown.removed, ['late']);
      expect([for (final n in shown.notices) n.id], ['soon', 'stays']);
    });

    testWidgets("in a group, an admin is told the server's no; a member "
        'only sees it', (tester) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(
          const Chat(
            id: 'm',
            user: User(id: 'm', name: 'Kandy trip'),
            isGroup: true,
            disappearingSeconds: 604800,
          ),
          [
            Message(
              id: 'g1',
              text: 'Leaving at six',
              time: DateTime.now(),
              isMe: false,
              senderId: amali.id,
              cursor: 1,
            ),
          ],
        );
      await _pumpApp(tester, chats: chats, groups: _FakeGroups(chats));
      await _login(tester);
      // Team Ballys: the user is its admin.
      await tester.tap(find.text('Team Ballys').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Team Ballys').last); // the header
      await tester.pumpAndSettle();
      final tile = find.byKey(const ValueKey('disappearing-messages'));
      expect(tile, findsOneWidget);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(said('Only group admins can change this.'), findsOneWidget);
      chats.refuseTimer = const ApiException('Forbidden', statusCode: 403);
      await tester.tap(find.byKey(const ValueKey('timer-7d')));
      await tester.pumpAndSettle();
      expect(chats.timersSet, [('c6', Disappearing.week)]);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text('Only group admins can change this.'),
        ),
        findsOneWidget,
      );
      RadioGroup<Disappearing> radios() =>
          tester.widget(find.byType(RadioGroup<Disappearing>));
      expect(radios().groupValue, Disappearing.off);

      // A member of Kandy trip.
      Navigator.of(
        tester.element(find.byType(DisappearingMessagesScreen)),
      ).push(
        MaterialPageRoute<void>(
          builder: (_) => const DisappearingMessagesScreen(chatId: 'm'),
        ),
      );
      await tester.pumpAndSettle();
      expect(radios().groupValue, Disappearing.week);
      await tester.tap(find.byKey(const ValueKey('timer-off')));
      await tester.pumpAndSettle();
      expect(chats.timersSet, hasLength(1));
      expect(
        tester
            .widget<RadioListTile<Disappearing>>(
              find.byKey(const ValueKey('timer-off')),
            )
            .enabled,
        isFalse,
      );
    });
  });

  group('privacy settings (MOBILE_INTEGRATION §7)', () {
    testWidgets('each switch goes to the server alone, shows at once, and '
        'is put back if that fails', (tester) async {
      final privacy = <String, Object?>{
        'hideLastSeen': false,
        'hideTyping': false,
        'hideReadReceipts': false,
      };
      final changes = <Map<String, dynamic>>[];
      var failing = false;
      // While set, a change waits for it.
      Completer<void>? hold;
      final api = ApiClient(
        httpClient: MockClient((request) async {
          if (!request.url.path.endsWith('/users/me/privacy')) {
            return http.Response(jsonEncode({'success': true}), 200);
          }
          if (request.method == 'PUT') {
            final change = jsonDecode(request.body) as Map<String, dynamic>;
            changes.add(change);
            await hold?.future;
            if (failing) {
              return http.Response(
                jsonEncode({'success': false, 'error': 'Try again later'}),
                400,
              );
            }
            privacy.addAll(change);
          }
          return http.Response(
            jsonEncode({'success': true, 'privacy': privacy}),
            200,
          );
        }),
      );
      await _pumpApp(tester, api: api);
      await _login(tester);
      await _openSettings(tester);
      await tester.tap(find.text('Privacy'));
      await tester.pumpAndSettle();
      bool shared(PrivacySwitch which) => tester
          .widget<SwitchListTile>(find.byKey(ValueKey('privacy-${which.name}')))
          .value;
      expect(PrivacySwitch.values.map(shared), everyElement(isTrue));

      // Typing off: at once, and only that one goes.
      hold = Completer();
      await tester.tap(find.text('Typing'));
      await tester.pump();
      expect(shared(PrivacySwitch.typing), isFalse);
      hold.complete();
      await tester.pumpAndSettle();
      expect(changes, [
        {'hideTyping': true},
      ]);
      expect(shared(PrivacySwitch.typing), isFalse);
      expect(shared(PrivacySwitch.lastSeen), isTrue);

      // Refused: on again, and why.
      failing = true;
      hold = Completer();
      await tester.tap(find.text('Read receipts'));
      await tester.pump();
      expect(shared(PrivacySwitch.readReceipts), isFalse);
      hold.complete();
      await tester.pumpAndSettle();
      expect(changes.last, {'hideReadReceipts': true});
      expect(shared(PrivacySwitch.readReceipts), isTrue);
      expect(find.text('Try again later'), findsOneWidget);
      expect(shared(PrivacySwitch.typing), isFalse);

      // As the server has them, the next time the app is unlocked too.
      privacy['hideLastSeen'] = true;
      await _leaveAndComeBack(tester);
      // Locked: nothing the private screens said stays.
      expect(find.text('Try again later'), findsNothing);
      await _enterCode(tester, '4821');
      await _openSettings(tester);
      await tester.tap(find.text('Privacy'));
      await tester.pumpAndSettle();
      expect(shared(PrivacySwitch.lastSeen), isFalse);
      expect(shared(PrivacySwitch.typing), isFalse);
      expect(shared(PrivacySwitch.readReceipts), isTrue);
    });
  });

  group('favourite chats', () {
    Finder tile(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(ChatTile));
    Finder star(String name) => find.descendant(
      of: tile(name),
      matching: find.byKey(const ValueKey('favourite')),
    );
    final stars = find.byKey(const ValueKey('favourite'));
    List<String> listed(WidgetTester tester) => [
      for (final tile in tester.widgetList<ChatTile>(find.byType(ChatTile)))
        tile.chat.user.name,
    ];
    // The fake server's chats.
    const nimali = 'c1', kasun = 'c2', dilini = 'c3', ruwan = 'c4';
    const sachini = 'c5', team = 'c6', amila = 'c7';

    Future<void> choose(WidgetTester tester, String name, String action) async {
      await tester.longPress(tile(name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    /// Past the fake server's answers.
    Future<void> settle(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    }

    testWidgets('are added and removed from the menu, on the server, with a '
        'star and a chip', (tester) async {
      final server = DummyChatRepository(DummyChatSource());
      final vault = MemoryVault();
      await _pumpApp(tester, chats: server, favourites: vault);
      await _login(tester);
      expect(stars, findsNothing);
      expect(
        [
          for (final chip in tester.widgetList<ChoiceChip>(
            find.byType(ChoiceChip),
          ))
            (chip.label as Text).data,
        ],
        ['All', 'Unread 2', 'Favourites', 'Groups'],
      );

      await _showChats(tester, ChatFilter.favourites);
      expect(listed(tester), isEmpty);
      expect(find.text('No favourites yet'), findsOneWidget);
      await tester.tap(find.text('View all chats'));
      await tester.pumpAndSettle();

      await choose(tester, 'Kasun Silva', 'Add to favourites');
      await choose(tester, 'Team Ballys', 'Add to favourites');
      expect(star('Kasun Silva'), findsOneWidget);
      expect(star('Team Ballys'), findsOneWidget);
      expect(stars, findsNWidgets(2));
      expect(server.favouritesAsked, [(kasun, true), (team, true)]);
      // Nothing of them on the phone.
      expect(vault.data, isEmpty);
      // It's not pinning: the order is the same.
      expect(listed(tester).last, isNot('Kasun Silva'));

      await _showChats(tester, ChatFilter.favourites);
      expect(listed(tester), unorderedEquals(['Kasun Silva', 'Team Ballys']));
      await choose(tester, 'Kasun Silva', 'Remove from favourites');
      expect(listed(tester), ['Team Ballys']);
      expect(server.favouritesAsked.last, (kasun, false));
      await _showChats(tester, ChatFilter.all);
      expect(star('Kasun Silva'), findsNothing);
    });

    testWidgets("come from the server: another device's too, through hiding "
        'the chat and a restart', (tester) async {
      final server = DummyChatRepository(DummyChatSource());
      await server.setFavourite(kasun, true);
      final auth = await _pumpApp(tester, chats: server);
      await _login(tester);
      expect(star('Kasun Silva'), findsOneWidget);
      expect(stars, findsOneWidget);

      await choose(tester, 'Kasun Silva', 'Hide chat');
      expect(tile('Kasun Silva'), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(star('Kasun Silva'), findsOneWidget);

      // Added on ChatWBee Web.
      await server.setFavourite(team, true);
      unawaited(_container(tester).read(chatsProvider.notifier).refresh());
      await settle(tester);
      expect(star('Team Ballys'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await auth.lock();
      await _pumpApp(tester, auth: auth, chats: server);
      await _enterCode(tester, '4821');
      expect(star('Kasun Silva'), findsOneWidget);
      expect(star('Team Ballys'), findsOneWidget);
    });

    testWidgets("that the server doesn't take go back, and say so", (
      tester,
    ) async {
      final server = DummyChatRepository(DummyChatSource());
      await _pumpApp(tester, chats: server);
      await _login(tester);
      server.favouriteErrors[kasun] = const ApiException('No connection.');
      await choose(tester, 'Kasun Silva', 'Add to favourites');
      expect(stars, findsNothing);
      expect(
        find.text("Couldn't add it to your favourites. Try again."),
        findsOneWidget,
      );

      server.favouriteErrors.clear();
      await choose(tester, 'Kasun Silva', 'Add to favourites');
      expect(star('Kasun Silva'), findsOneWidget);
      server.favouriteErrors[kasun] = const ApiException('No connection.');
      await choose(tester, 'Kasun Silva', 'Remove from favourites');
      expect(star('Kasun Silva'), findsOneWidget);
      expect(
        find.text("Couldn't remove it from your favourites. Try again."),
        findsOneWidget,
      );
    });

    testWidgets('only the last change counts, whichever answer comes last', (
      tester,
    ) async {
      // The "add" is answered after the "remove".
      final server = _SlowFavourites([(4, false), (1, false)]);
      await _pumpApp(tester, chats: server);
      await _login(tester);
      await choose(tester, 'Kasun Silva', 'Add to favourites');
      expect(star('Kasun Silva'), findsOneWidget);
      await choose(tester, 'Kasun Silva', 'Remove from favourites');
      expect(stars, findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(stars, findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(stars, findsNothing);
    });

    testWidgets("a change that fails after a later one doesn't undo it", (
      tester,
    ) async {
      // Add (fails, answered last), remove, add again.
      final server = _SlowFavourites([(4, true), (1, false), (1, false)]);
      await _pumpApp(tester, chats: server);
      await _login(tester);
      await choose(tester, 'Kasun Silva', 'Add to favourites');
      await choose(tester, 'Kasun Silva', 'Remove from favourites');
      await choose(tester, 'Kasun Silva', 'Add to favourites');
      expect(star('Kasun Silva'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(star('Kasun Silva'), findsOneWidget);
    });

    testWidgets('kept on the phone by an earlier version move to the server '
        'once, then leave the phone', (tester) async {
      final server = DummyChatRepository(DummyChatSource());
      await server.setFavourite(team, true);
      await server.hide(dilini);
      server.favouritesAsked.clear();
      server.favouriteErrors[ruwan] = const ApiException(
        'You are not in this chat.',
        statusCode: 403,
      );
      server.favouriteErrors[sachini] = const ApiException('No connection.');
      server.favouriteErrors[amila] = TimeoutException('No answer.');
      final vault = MemoryVault()
        ..data = {
          '+94771234567': [kasun, team, dilini, 'gone', ruwan, sachini, amila],
          '+94779999999': [nimali],
        };
      await _pumpApp(tester, chats: server, favourites: vault);
      await _login(tester);
      await settle(tester);
      // Not Team Ballys, a favourite there already, nor the deleted chat.
      expect(
        server.favouritesAsked,
        unorderedEquals([
          (kasun, true),
          (dilini, true),
          (ruwan, true),
          (sachini, true),
          (amila, true),
        ]),
      );
      expect(star('Kasun Silva'), findsOneWidget);
      expect(star('Team Ballys'), findsOneWidget);
      expect(star('Ruwan Jayasinghe'), findsNothing);
      expect(star('Sachini Wickrama'), findsNothing);
      final hidden = _container(tester).read(hiddenChatsProvider).value!;
      expect(hidden.single.isFavourite, isTrue);
      // Those that couldn't go wait; another account's aren't touched.
      expect(vault.data, {
        '+94771234567': [sachini, amila],
        '+94779999999': [nimali],
      });

      server.favouriteErrors.clear();
      server.favouritesAsked.clear();
      await _leaveAndComeBack(tester);
      await _enterCode(tester, '4821');
      await settle(tester);
      expect(server.favouritesAsked, [(sachini, true), (amila, true)]);
      expect(star('Sachini Wickrama'), findsOneWidget);
      expect(vault.data, {
        '+94779999999': [nimali],
      });

      server.favouritesAsked.clear();
      await _leaveAndComeBack(tester);
      await _enterCode(tester, '4821');
      await settle(tester);
      expect(server.favouritesAsked, isEmpty);
    });

    testWidgets('kept on the phone wait, if Hidden chats '
        "can't be fetched, when they aren't on the chat list", (tester) async {
      final server = _NoHiddenChats();
      await server.hide(dilini);
      final vault = MemoryVault()
        ..data = {
          '+94771234567': [kasun, dilini],
        };
      await _pumpApp(tester, chats: server, favourites: vault);
      await _login(tester);
      await settle(tester);
      expect(server.favouritesAsked, [(kasun, true)]);
      expect(vault.data, {
        '+94771234567': [dilini],
      });
    });

    testWidgets("kept on the phone don't move after a wrong PIN, only after "
        'the right one', (tester) async {
      final auth = FakeAuthRepository();
      final server = _SlowServer(auth);
      final vault = MemoryVault();
      await _pumpApp(tester, auth: auth, chats: server, favourites: vault);
      await _login(tester);
      vault.data = {
        '+94771234567': [kasun, 'deleted'],
      };
      await _leaveAndComeBack(tester);
      await _enterCode(tester, '1111');
      expect(auth.emptyMode, isTrue);
      await settle(tester);
      expect(server.favouritesAsked, isEmpty);
      expect(vault.data, {
        '+94771234567': [kasun, 'deleted'],
      });

      await _leaveAndComeBack(tester);
      await _enterCode(tester, '4821');
      await settle(tester);
      // A chat on neither list was deleted: no favourite now.
      expect(server.favouritesAsked, [(kasun, true)]);
      expect(star('Kasun Silva'), findsOneWidget);
      expect(vault.data, isEmpty);
    });

    testWidgets('"erase this phone" forgets those still on it', (tester) async {
      final vault = MemoryVault()
        ..data = {
          '+94779999999': [nimali],
        };
      await _pumpApp(tester, favourites: vault);
      await _login(tester);
      await settle(tester);
      expect(vault.data, hasLength(1));
      unawaited(
        _container(
          tester,
        ).read(authProvider.notifier).signOut(erasePhone: true),
      );
      await tester.pumpAndSettle();
      expect(vault.data, isEmpty);
    });

    testWidgets("signed out by another device, the phone forgets the user's "
        'still on it', (tester) async {
      final push = FakePushService();
      final server = DummyChatRepository(DummyChatSource());
      server.favouriteErrors[kasun] = const ApiException('No connection.');
      final vault = MemoryVault()
        ..data = {
          '+94771234567': [kasun],
          '+94779999999': [nimali],
        };
      await _pumpApp(tester, push: push, chats: server, favourites: vault);
      await _login(tester);
      await settle(tester);
      expect(vault.data, hasLength(2));
      push.arrive({'msg_type': '11', 'action': 'device_signed_out'});
      await tester.pumpAndSettle();
      expect(vault.data.keys, ['+94779999999']);
    });

    testWidgets('show nothing after a wrong PIN, and are still there later', (
      tester,
    ) async {
      final auth = FakeAuthRepository();
      await _pumpApp(tester, auth: auth, chats: _SlowServer(auth));
      await _login(tester);
      await choose(tester, 'Kasun Silva', 'Add to favourites');
      await _leaveAndComeBack(tester);
      await _enterCode(tester, '1111');
      expect(auth.emptyMode, isTrue);
      await _showChats(tester, ChatFilter.favourites);
      expect(listed(tester), isEmpty);
      expect(find.text('No favourites yet'), findsOneWidget);

      await _leaveAndComeBack(tester);
      await _enterCode(tester, '4821');
      expect(listed(tester), ['Kasun Silva']);
      expect(stars, findsOneWidget);
    });

    testWidgets('the menu fits on a small phone', (tester) async {
      await _pumpApp(tester);
      tester.view.physicalSize = const Size(750, 1334);
      tester.view.devicePixelRatio = 2;
      await _login(tester);
      await Scrollable.ensureVisible(
        tester.element(tile('Nimali Perera')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.longPress(tile('Nimali Perera'));
      await tester.pumpAndSettle();
      // All of it at once, without scrolling.
      for (final action in [
        'Unpin chat',
        'Add to favourites',
        'Mute notifications',
        'Hide chat',
        'Block',
        'Delete chat',
      ]) {
        expect(find.text(action).hitTestable(), findsOneWidget);
      }
    });
  });

  group('starred and pinned messages, kept on the server', () {
    const amali = User(id: '+94770000041', name: 'Amali Fernando');
    // A chat of 40 messages with Amali, the even ones the user's.
    DummyChatRepository serving() =>
        DummyChatRepository(DummyChatSource())
          ..serve(const Chat(id: 'a', user: amali), [
            for (var i = 1; i <= 40; i++)
              Message(
                id: 'm$i',
                text: 'Message $i',
                time: DateTime.now().subtract(Duration(minutes: 41 - i)),
                isMe: i.isEven,
                senderId: i.isEven ? 'me' : amali.id,
                cursor: i,
                status: MessageStatus.read,
              ),
          ]);

    Finder said(String text) => find.descendant(
      of: find.byType(MessageBubble),
      matching: find.text(text),
    );
    Finder bubble(String text) =>
        find.ancestor(of: said(text), matching: find.byType(MessageBubble));
    Finder mark(String text, String which) => find.descendant(
      of: bubble(text),
      matching: find.byKey(ValueKey('$which-mark')),
    );
    final bar = find.byType(PinnedBar);
    Finder inBar(String text) =>
        find.descendant(of: bar, matching: find.text(text));
    bool lit(WidgetTester tester, String text) =>
        tester.widget<MessageBubble>(bubble(text)).highlighted;

    Future<void> open(WidgetTester tester, DummyChatRepository chats) async {
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(find.text(amali.name));
      await tester.pumpAndSettle();
    }

    Future<void> choose(WidgetTester tester, String text, String action) async {
      await tester.longPress(said(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    testWidgets('are starred and pinned from the message menu, marked beside '
        'the time', (tester) async {
      final chats = serving();
      await open(tester, chats);
      expect(mark('Message 40', 'starred'), findsNothing);

      await choose(tester, 'Message 40', 'Star');
      expect(mark('Message 40', 'starred'), findsOneWidget);
      expect(chats.starred['a'], ['m40']);
      await choose(tester, 'Message 39', 'Star');
      expect(mark('Message 39', 'starred'), findsOneWidget);

      await choose(tester, 'Message 40', 'Unstar');
      expect(mark('Message 40', 'starred'), findsNothing);
      expect(chats.starred['a'], ['m39']);

      expect(bar, findsNothing);
      await choose(tester, 'Message 39', 'Pin');
      expect(mark('Message 39', 'pinned'), findsOneWidget);
      expect(chats.pinned['a'], ['m39']);
      expect(inBar('Pinned message'), findsOneWidget);
      expect(inBar('Message 39'), findsOneWidget);
      await choose(tester, 'Message 39', 'Unpin');
      expect(mark('Message 39', 'pinned'), findsNothing);
      expect(bar, findsNothing);
      expect(chats.marksAsked, [
        ('star', 'a', 'm40'),
        ('star', 'a', 'm39'),
        ('unstar', 'a', 'm40'),
        ('pin', 'a', 'm39'),
        ('unpin', 'a', 'm39'),
      ]);
    });

    testWidgets('the pinned bar shows the newest pinned first, goes to each '
        'in turn, older ones too, and unpins', (tester) async {
      final chats = serving()
        ..pageSize = 20
        ..pinned['a'] = ['m3', 'm38'];
      await open(tester, chats);
      // Message 3 isn't loaded: looked up for the bar.
      expect(find.text('Message 3'), findsNothing);
      expect(inBar('Pinned message 1 of 2'), findsOneWidget);
      expect(inBar('Message 38'), findsOneWidget);

      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(lit(tester, 'Message 38'), isTrue);
      expect(inBar('Pinned message 2 of 2'), findsOneWidget);
      expect(inBar('Message 3'), findsOneWidget);

      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(lit(tester, 'Message 3'), isTrue);
      expect(mark('Message 3', 'pinned'), findsOneWidget);
      expect(inBar('Pinned message 1 of 2'), findsOneWidget);

      // One pinned now shows first.
      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(inBar('Pinned message 2 of 2'), findsOneWidget);
      expect(lit(tester, 'Message 38'), isTrue);
      await choose(tester, 'Message 37', 'Pin');
      expect(inBar('Pinned message 1 of 3'), findsOneWidget);
      expect(inBar('Message 37'), findsOneWidget);
      await choose(tester, 'Message 37', 'Unpin');
      expect(inBar('Pinned message 1 of 2'), findsOneWidget);
      expect(inBar('Message 38'), findsOneWidget);

      await tester.longPress(bar);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unpin'));
      await tester.pumpAndSettle();
      expect(chats.pinned['a'], ['m3']);
      expect(inBar('Pinned message'), findsOneWidget);
      expect(inBar('Message 3'), findsOneWidget);
    });

    testWidgets("a group's pinned bar says who wrote it", (tester) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(
          const Chat(
            id: 'g',
            user: User(id: 'g', name: 'Ballys crew'),
            isGroup: true,
            members: [ChatMember(amali)],
          ),
          [
            Message(
              id: 'g1',
              text: 'Hello team',
              time: DateTime.now(),
              isMe: false,
              senderId: amali.id,
            ),
          ],
        )
        ..pinned['g'] = ['g1'];
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(find.text('Ballys crew'));
      await tester.pumpAndSettle();
      expect(inBar('Amali Fernando: Hello team'), findsOneWidget);
    });

    testWidgets('changes made on another device show within seconds, while '
        'the chat is open', (tester) async {
      final chats = serving();
      await open(tester, chats);
      chats.starred['a'] = ['m40'];
      chats.pinned['a'] = ['m39'];
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(mark('Message 40', 'starred'), findsOneWidget);
      expect(inBar('Message 39'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      final read = chats.marksRead;
      await tester.pump(const Duration(seconds: 20));
      expect(chats.marksRead, read);
    });

    testWidgets("one the server doesn't take goes back, and says why", (
      tester,
    ) async {
      final chats = serving()
        ..markErrors['m40'] = const ApiException(
          'This message was deleted.',
          statusCode: 404,
        );
      await open(tester, chats);
      await choose(tester, 'Message 40', 'Star');
      expect(mark('Message 40', 'starred'), findsNothing);
      expect(find.text('This message was deleted.'), findsOneWidget);
    });

    testWidgets('only the last change counts, whichever answer comes last', (
      tester,
    ) async {
      // The star is answered after the unstar.
      final chats = _SlowMarks(serving(), [3000, 1000]);
      await open(tester, chats);
      await choose(tester, 'Message 40', 'Star');
      expect(mark('Message 40', 'starred'), findsOneWidget);
      await choose(tester, 'Message 40', 'Unstar');
      expect(mark('Message 40', 'starred'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(mark('Message 40', 'starred'), findsNothing);
    });

    testWidgets('a change on its way stays through a read meanwhile', (
      tester,
    ) async {
      // The server takes 7 s, past the next read.
      final chats = _SlowMarks(serving(), [7000], late: true);
      await open(tester, chats);
      await choose(tester, 'Message 40', 'Star');
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(chats.marksRead, greaterThan(1));
      expect(mark('Message 40', 'starred'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(mark('Message 40', 'starred'), findsOneWidget);
    });

    testWidgets("a change that fails after a later one doesn't undo it", (
      tester,
    ) async {
      // Star (fails, answered last), unstar, star again.
      final chats = _SlowMarks(serving(), [4000, 100, 100], fails: {0});
      await open(tester, chats);
      await choose(tester, 'Message 40', 'Star');
      await choose(tester, 'Message 40', 'Unstar');
      await choose(tester, 'Message 40', 'Star');
      expect(mark('Message 40', 'starred'), findsOneWidget);
      while (!chats.failed) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump();
      expect(mark('Message 40', 'starred'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets("marks read before a change, and answered after it, don't "
        'undo it', (tester) async {
      final chats = _SlowMarks(serving(), [100]);
      await open(tester, chats);
      chats.readDelay = const Duration(seconds: 8);
      // A read starts meanwhile, before the star.
      await tester.pump(const Duration(seconds: 5));
      await choose(tester, 'Message 40', 'Star');
      expect(mark('Message 40', 'starred'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await tester.pump();
      expect(mark('Message 40', 'starred'), findsOneWidget);
      // The read after it, still on its way.
      chats.readDelay = null;
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets("an album shows its photos' star and pin", (tester) async {
      Message photo(String id, int at) => Message(
        id: id,
        text: '',
        time: DateTime.now().subtract(Duration(minutes: 10 - at)),
        isMe: true,
        albumId: 'album',
        cursor: at,
        status: MessageStatus.read,
        attachment: MessageAttachment(
          kind: AttachmentKind.image,
          id: 'a-$id',
          url: '/uploads/$id',
          key: 'key',
          digest: 'digest',
          fileName: '$id.jpg',
          size: 1000,
        ),
      );
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'a', user: amali), [
          photo('p1', 1),
          photo('p2', 2),
        ])
        ..starred['a'] = ['p2'];
      await _pumpApp(tester, chats: chats, attachments: _FakeAttachments());
      await _login(tester);
      await tester.tap(find.text(amali.name));
      await tester.pumpAndSettle();
      final album = find.byType(AlbumBubble);
      Finder inAlbum(String which) => find.descendant(
        of: album,
        matching: find.byKey(ValueKey('$which-mark')),
      );
      expect(inAlbum('starred'), findsOneWidget);
      expect(inAlbum('pinned'), findsNothing);
      await tester.longPress(find.byKey(const ValueKey('album-p1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pin'));
      await tester.pumpAndSettle();
      expect(inAlbum('pinned'), findsOneWidget);
      expect(chats.pinned['a'], ['p1']);
    });

    testWidgets("a group's info has its starred messages too", (tester) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..starred['c6'] = ['m8'];
      await _pumpApp(tester, chats: chats, groups: _FakeGroups(chats));
      await _login(tester);
      await tester.tap(find.text('Team Ballys').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Team Ballys').last); // the header
      await tester.pumpAndSettle();
      final tile = find.byType(StarredMessagesTile);
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.descendant(of: tile, matching: find.text('1')),
        findsOneWidget,
      );
    });

    testWidgets('a message deleted for everyone elsewhere leaves the bar, and '
        'shows no star', (tester) async {
      final chats = serving()
        ..starred['a'] = ['m39']
        ..pinned['a'] = ['m39'];
      await open(tester, chats);
      expect(inBar('Message 39'), findsOneWidget);
      await chats.deleteForEveryone('a', 'm39');
      await _container(
        tester,
      ).read(conversationProvider('a').notifier).refreshMessage('m39');
      await tester.pump();
      expect(bar, findsNothing);
      expect(
        find.descendant(
          of: find.byType(ChatScreen),
          matching: find.byKey(const ValueKey('starred-mark')),
        ),
        findsNothing,
      );
    });

    testWidgets('a deleted message loses its star and pin', (tester) async {
      final chats = serving()
        ..starred['a'] = ['m40']
        ..pinned['a'] = ['m40'];
      await open(tester, chats);
      expect(inBar('Message 40'), findsOneWidget);
      await choose(tester, 'Message 40', 'Delete');
      await tester.tap(find.byKey(const ValueKey('delete-selected')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(said('Message 40'), findsNothing);
      expect(bar, findsNothing);
      expect(chats.starred['a'], isEmpty);
      final marks = _container(tester).read(messageMarksProvider('a')).value!;
      expect(marks.starred, isEmpty);
      expect(marks.pinned, isEmpty);
    });

    testWidgets('"Starred messages" lists them all, the newest star first; '
        'each opens its chat there, or is unstarred', (tester) async {
      final chats = serving()
        ..pageSize = 20
        ..starred['a'] = ['m3']
        ..starred['c6'] = ['m8'];
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Starred messages'));
      await tester.pumpAndSettle();
      expect(find.byType(StarredMessagesScreen), findsOneWidget);
      final rows = [
        for (final row in tester.widgetList<MessageBubble>(
          find.byType(MessageBubble),
        ))
          row.message.text,
      ];
      expect(rows, ['Great work everyone!', 'Message 3']);
      expect(find.text('You ▸ Team Ballys'), findsOneWidget);
      expect(find.text('Amali Fernando ▸ You'), findsOneWidget);
      expect(mark('Message 3', 'starred'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('starred-m3')));
      // Lit up for a moment, once there: older messages load first.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(lit(tester, 'Message 3'), isTrue);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.longPress(find.byKey(const ValueKey('starred-m8')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unstar'));
      await tester.pumpAndSettle();
      expect(find.text('Great work everyone!'), findsNothing);
      expect(chats.starred['c6'], isEmpty);
      await tester.longPress(find.byKey(const ValueKey('starred-m3')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unstar'));
      await tester.pumpAndSettle();
      expect(find.text('No starred messages'), findsOneWidget);
    });

    testWidgets("a chat's own, from its info, back to the chat at the "
        'message', (tester) async {
      final chats = serving()
        ..pageSize = 20
        ..starred['a'] = ['m3']
        ..starred['c6'] = ['m8'];
      await open(tester, chats);
      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text(amali.name),
        ),
      );
      await tester.pumpAndSettle();
      final tile = find.byType(StarredMessagesTile);
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.descendant(of: tile, matching: find.text('1')),
        findsOneWidget,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('Great work everyone!'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('starred-m3')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(StarredMessagesScreen), findsNothing);
      expect(find.byType(ContactInfoScreen), findsNothing);
      // The same chat, not another on top.
      expect(find.byType(ChatScreen, skipOffstage: false), findsOneWidget);
      expect(lit(tester, 'Message 3'), isTrue);
    });

    testWidgets("starred messages that can't be loaded offer to try again", (
      tester,
    ) async {
      final chats = _FlakyStarred(serving()..starred['a'] = ['m3']);
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Starred messages'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't load your starred messages."), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Message 3'), findsOneWidget);
    });
  });

  group('deleting several messages at once (MOBILE_INTEGRATION §7)', () {
    const amali = User(id: '+94770000041', name: 'Amali Fernando');
    Message text(int i) => Message(
      id: 'm$i',
      text: 'Message $i',
      time: DateTime.now().subtract(Duration(minutes: 20 - i)),
      isMe: i.isEven,
      senderId: i.isEven ? 'me' : amali.id,
      cursor: i,
      status: MessageStatus.read,
    );
    // Six messages with Amali, the even ones the user's, and a line from
    // the app that can't be deleted.
    DummyChatRepository serving() => DummyChatRepository(DummyChatSource())
      ..serve(const Chat(id: 'a', user: amali), [
        for (var i = 1; i <= 3; i++) text(i),
        Message(
          id: 's1',
          text: 'Missed voice call',
          time: DateTime.now().subtract(
            const Duration(minutes: 16, seconds: 30),
          ),
          isMe: false,
          kind: MessageKind.system,
          cursor: 30,
        ),
        for (var i = 4; i <= 6; i++) text(i),
      ]);

    Finder said(String text) => find.descendant(
      of: find.byType(MessageBubble),
      matching: find.text(text),
    );
    Finder row(String text) => find.ancestor(
      of: find.text(text),
      matching: find.byType(SelectableRow),
    );
    Finder tick(String id) => find.byKey(ValueKey('tick-$id'));
    bool ticked(WidgetTester tester, String id) =>
        tester.widget<Icon>(tick(id)).icon == Icons.check_circle_rounded;
    final count = find.byKey(const ValueKey('selected-count'));
    String counted(WidgetTester tester) => tester.widget<Text>(count).data!;
    final deleteButton = find.byKey(const ValueKey('delete-selected'));
    final confirm = find.widgetWithText(TextButton, 'Delete');
    List<String> shown(WidgetTester tester) => [
      for (final m in _container(
        tester,
      ).read(conversationProvider('a')).requireValue.messages)
        m.id,
    ];

    Future<void> open(WidgetTester tester, DummyChatRepository chats) async {
      await _pumpApp(tester, chats: chats, attachments: _FakeAttachments());
      await _login(tester);
      await tester.tap(find.text(amali.name));
      await tester.pumpAndSettle();
    }

    /// "Delete" in [text]'s menu.
    Future<void> startWith(WidgetTester tester, String text) async {
      await tester.longPress(said(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    }

    Future<void> toggle(WidgetTester tester, String text) async {
      await tester.tap(row(text));
      await tester.pumpAndSettle();
    }

    testWidgets('"Delete" in the menu chooses the message; tapping a row '
        'anywhere ticks or unticks it, and nothing moves', (tester) async {
      final chats = serving();
      await open(tester, chats);
      final mine = tester.getRect(said('Message 4'));
      final theirs = tester.getRect(said('Message 3'));

      await tester.longPress(said('Message 6'));
      await tester.pumpAndSettle();
      expect(find.text('Delete for everyone'), findsOneWidget); // its own
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete for me?'), findsNothing); // not yet asked
      expect(counted(tester), '1 selected');
      expect(ticked(tester, 'm6'), isTrue);
      expect(ticked(tester, 'm5'), isFalse);
      expect(tick('s1'), findsNothing); // can't be deleted
      // The bar is in place of the message box.
      expect(find.byType(MessageInput).hitTestable(), findsNothing);
      // The user's own bubbles stay put; others' move over for the tick,
      // keeping their size, so nothing in the list moves up or down.
      expect(tester.getRect(said('Message 4')), mine);
      expect(
        tester.getRect(said('Message 3')),
        theirs.shift(const Offset(32, 0)),
      );
      expect(
        tester.getTopLeft(tick('m3')).dx,
        lessThan(tester.getTopLeft(said('Message 3')).dx),
      );

      // On the bubble, beside it, or on the tick.
      await toggle(tester, 'Message 5');
      expect(counted(tester), '2 selected');
      await tester.tapAt(
        tester.getRect(row('Message 3')).centerRight - const Offset(4, 0),
      ); // its empty side
      await tester.pumpAndSettle();
      expect(counted(tester), '3 selected');
      await tester.tap(tick('m2'));
      await tester.pumpAndSettle();
      expect(counted(tester), '4 selected');
      await toggle(tester, 'Message 5');
      expect(counted(tester), '3 selected');
      expect(ticked(tester, 'm5'), isFalse);
      Color tint(String text) => tester
          .widget<ColoredBox>(
            find
                .descendant(of: row(text), matching: find.byType(ColoredBox))
                .first,
          )
          .color;
      expect(tint('Message 6'), isNot(Colors.transparent));
      expect(tint('Message 5'), Colors.transparent);
      // A long press ticks too, without the menu.
      await tester.longPress(row('Message 1'));
      await tester.pumpAndSettle();
      expect(find.text('Reply'), findsNothing);
      expect(counted(tester), '4 selected');
      // The app's line can't be.
      await toggle(tester, 'Missed voice call');
      expect(counted(tester), '4 selected');
      // Nothing in a row opens meanwhile.
      expect(find.byType(ForwardButton), findsNothing);
      expect(tester.getRect(said('Message 4')), mine);
      expect(chats.deletedForMe, isEmpty);
    });

    testWidgets('Delete asks first, then deletes them all, a call each', (
      tester,
    ) async {
      final chats = serving();
      await open(tester, chats);
      await startWith(tester, 'Message 6');
      await toggle(tester, 'Message 3');
      await toggle(tester, 'Message 5');
      await toggle(tester, 'Message 5');
      expect(counted(tester), '2 selected');

      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('Delete 2 messages?'), findsOneWidget);
      expect(
        find.text(
          'Deleted only for you, on all your devices. '
          'Others can still see them.',
        ),
        findsOneWidget,
      );
      // Not yet.
      await tester.tap(find.widgetWithText(TextButton, 'Cancel').last);
      await tester.pumpAndSettle();
      expect(chats.deletedForMe, isEmpty);
      expect(counted(tester), '2 selected');

      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      final listed = chats.listsAsked;
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(chats.deletedForMe, ['m3', 'm6']);
      expect(said('Message 3'), findsNothing);
      expect(said('Message 6'), findsNothing);
      expect(said('Message 5'), findsOneWidget);
      expect(count, findsNothing);
      expect(find.byType(MessageInput).hitTestable(), findsOneWidget);
      expect(tick('m5'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      // Once, for the newest message left.
      expect(chats.listsAsked - listed, 1);

      // One by itself says so.
      await startWith(tester, 'Message 5');
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('Delete 1 message?'), findsOneWidget);
      expect(
        find.text(
          'Deleted only for you, on all your devices. '
          'Others can still see it.',
        ),
        findsOneWidget,
      );
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(chats.deletedForMe, ['m3', 'm6', 'm5']);
      await tester.pump(const Duration(seconds: 1)); // the chat list
    });

    testWidgets('none ticked, there is nothing to delete', (tester) async {
      final chats = serving();
      await open(tester, chats);
      await startWith(tester, 'Message 6');
      await toggle(tester, 'Message 6');
      expect(counted(tester), '0 selected');
      expect(tester.widget<FilledButton>(deleteButton).onPressed, isNull);
      await toggle(tester, 'Message 4');
      expect(tester.widget<FilledButton>(deleteButton).onPressed, isNotNull);
    });

    testWidgets('Cancel and Back leave without deleting, and what was typed '
        'stays', (tester) async {
      final chats = serving();
      await open(tester, chats);
      await tester.enterText(find.byType(TextField), 'Half typed');
      await tester.pumpAndSettle();
      await startWith(tester, 'Message 6');
      expect(count, findsOneWidget);
      // The keyboard goes.
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: find.byType(MessageInput),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .hasFocus,
        isFalse,
      );

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(count, findsNothing);
      expect(tick('m6'), findsNothing);
      expect(find.text('Half typed'), findsOneWidget);

      await startWith(tester, 'Message 6');
      await toggle(tester, 'Message 5');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(count, findsNothing);
      expect(find.text('Half typed'), findsOneWidget);
      // Choosing again starts afresh.
      await startWith(tester, 'Message 4');
      expect(counted(tester), '1 selected');
      expect(ticked(tester, 'm6'), isFalse);
      await tester.binding.handlePopRoute(); // Android's back
      await tester.pumpAndSettle();
      expect(count, findsNothing);
      expect(chats.deletedForMe, isEmpty);
      expect(said('Message 6'), findsOneWidget);

      // Back then leaves the chat.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
    });

    testWidgets('an album is one choice: its photos are ticked and deleted '
        'together', (tester) async {
      Message photo(String id, int at, {String? album = 'album'}) => Message(
        id: id,
        text: '',
        time: DateTime.now().subtract(Duration(minutes: 10 - at)),
        isMe: true,
        albumId: album,
        cursor: 10 + at,
        status: MessageStatus.read,
        attachment: MessageAttachment(
          kind: AttachmentKind.image,
          id: 'a-$id',
          url: '/uploads/$id',
          key: 'key',
          digest: 'digest',
          fileName: '$id.jpg',
          size: 1000,
        ),
      );
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'a', user: amali), [
          text(1),
          photo('p1', 1),
          photo('p2', 2),
          photo('p3', 3),
          photo('q1', 4, album: null),
        ]);
      await open(tester, chats);
      final forward = find.byType(ForwardButton);
      expect(forward, findsNWidgets(2)); // the album's, and the photo's
      await tester.longPress(find.byKey(const ValueKey('album-p2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(counted(tester), '3 selected');
      expect(tick('p1'), findsOneWidget); // one for the album
      expect(tick('p2'), findsNothing);
      expect(ticked(tester, 'p1'), isTrue);
      expect(ticked(tester, 'q1'), isFalse);
      expect(forward, findsNothing); // nothing opens meanwhile

      await tester.tap(tick('p1'));
      await tester.pumpAndSettle();
      expect(counted(tester), '0 selected');
      await tester.tap(tick('p1'));
      await tester.pumpAndSettle();
      expect(counted(tester), '3 selected');
      await toggle(tester, 'Message 1');
      expect(counted(tester), '4 selected');

      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('Delete 4 messages?'), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(chats.deletedForMe, ['m1', 'p1', 'p2', 'p3']);
      expect(find.byType(AlbumBubble), findsNothing);
      expect(forward, findsOneWidget);
      await tester.pump(const Duration(seconds: 1)); // the chat list
    });

    testWidgets('a photo joining a ticked album leaves it unticked, until '
        'it is tapped', (tester) async {
      Message photo(String id, int at) => Message(
        id: id,
        text: '',
        time: DateTime.now().subtract(Duration(minutes: 10 - at)),
        isMe: false,
        senderId: amali.id,
        albumId: 'album',
        cursor: 10 + at,
        status: MessageStatus.read,
        attachment: MessageAttachment(
          kind: AttachmentKind.image,
          id: 'a-$id',
          url: '/uploads/$id',
          key: 'key',
          digest: 'digest',
          fileName: '$id.jpg',
          size: 1000,
        ),
      );
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'a', user: amali), [
          text(1),
          photo('p1', 1),
          photo('p2', 2),
        ]);
      await open(tester, chats);
      await tester.longPress(find.byKey(const ValueKey('album-p1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(ticked(tester, 'p1'), isTrue);

      // Still coming in.
      chats.receive('a', photo('p3', 3));
      await tester.pump(const Duration(seconds: 5)); // caught up
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(
        tester.widget<AlbumBubble>(find.byType(AlbumBubble)).messages,
        hasLength(3),
      );
      expect(counted(tester), '2 selected');
      expect(ticked(tester, 'p1'), isFalse);
      await tester.tap(tick('p1'));
      await tester.pumpAndSettle();
      expect(counted(tester), '3 selected');
      expect(ticked(tester, 'p1'), isTrue);
      await tester.tap(tick('p1'));
      await tester.pumpAndSettle();
      expect(counted(tester), '0 selected');
    });

    testWidgets("those that couldn't be deleted come back in their place, "
        'still ticked, and the user is told how many', (tester) async {
      final chats = serving()..deleteForMeErrors.addAll(['m3', 'm4']);
      await open(tester, chats);
      await startWith(tester, 'Message 3');
      await toggle(tester, 'Message 4');
      await toggle(tester, 'Message 6');
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      final listed = chats.listsAsked;
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(chats.deletedForMe, ['m3', 'm4', 'm6']);
      expect(shown(tester), ['m1', 'm2', 'm3', 's1', 'm4', 'm5']);
      expect(
        find.text("2 messages couldn't be deleted. Try again."),
        findsOneWidget,
      );
      // Above the bar, so Delete can be tapped again.
      expect(
        tester
            .getRect(find.text("2 messages couldn't be deleted. Try again."))
            .bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const ValueKey('selection-bar'))).top,
        ),
      );
      expect(counted(tester), '2 selected');
      expect(ticked(tester, 'm3'), isTrue);
      expect(ticked(tester, 'm4'), isTrue);
      expect(ticked(tester, 'm5'), isFalse);
      expect(chats.listsAsked - listed, 1); // one went

      chats.deleteForMeErrors.remove('m3');
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('Delete 2 messages?'), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(
        find.text("1 message couldn't be deleted. Try again."),
        findsOneWidget,
      );
      expect(counted(tester), '1 selected');
      expect(shown(tester), ['m1', 'm2', 's1', 'm4', 'm5']);

      // None went: the chat list isn't asked.
      final before = chats.listsAsked;
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(chats.listsAsked, before);
      expect(counted(tester), '1 selected');

      chats.deleteForMeErrors.clear();
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('Delete 1 message?'), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(count, findsNothing);
      expect(shown(tester), ['m1', 'm2', 's1', 'm5']);
      await tester.pump(const Duration(seconds: 1)); // the chat list
    });

    testWidgets('they go at once, gone from the chat right away, four '
        'calls at a time', (tester) async {
      final chats = serving()
        ..deleteForMeDelay = const Duration(milliseconds: 300);
      await open(tester, chats);
      await startWith(tester, 'Message 6');
      for (var i = 1; i <= 5; i++) {
        await toggle(tester, 'Message $i');
      }
      expect(counted(tester), '6 selected');
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pump();
      expect(said('Message 1'), findsNothing);
      expect(count, findsNothing);
      expect(chats.deletingForMe, 4);
      await tester.pump(const Duration(milliseconds: 300));
      expect(chats.deletingForMe, 2);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(chats.mostDeletingForMe, 4);
      expect(chats.deletedForMe, hasLength(6));
      expect(shown(tester), ['s1']);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(seconds: 1)); // the chat list
    });
  });

  group('deleting calls from Recents (MOBILE_INTEGRATION §11)', () {
    CallLogEntry call(String id, String name, int minutesAgo) => CallLogEntry(
      callId: id,
      chatId: 'chat-$id',
      time: DateTime.now().subtract(Duration(minutes: minutesAgo)),
      others: [User(id: 'u-$name', name: name)],
    );
    FakeCallsRepository serving() => FakeCallsRepository()
      ..recent = [
        call('k1', 'Kasun Silva', 5),
        call('n1', 'Nimali Perera', 10),
        call('k2', 'Kasun Silva', 15),
        call('r1', 'Ruwan Jayasinghe', 20),
      ];

    Future<void> openCalls(
      WidgetTester tester,
      FakeCallsRepository calls,
    ) async {
      await _pumpApp(tester, calls: calls);
      await _login(tester);
      await tester.tap(find.text('Calls'));
      // With older calls to come, a spinner turns at the end.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    Finder swipeable(String id) => find.byKey(ValueKey('call-$id'));
    Finder tick(String id) => find.byKey(ValueKey('tick-$id'));
    Finder row(String id) =>
        find.ancestor(of: tick(id), matching: find.byType(ListTile));
    bool ticked(WidgetTester tester, String id) =>
        tester.widget<Icon>(tick(id)).icon == Icons.check_circle_rounded;
    final count = find.byKey(const ValueKey('selected-count'));
    String counted(WidgetTester tester) => tester.widget<Text>(count).data!;
    final bar = find.byKey(const ValueKey('calls-select-bar'));
    final deleteButton = find.byKey(const ValueKey('delete-selected'));
    final confirm = find.widgetWithText(TextButton, 'Delete');
    final selectAll = find.widgetWithText(TextButton, 'Select all');
    List<String> listed(WidgetTester tester) => [
      for (final call in _container(
        tester,
      ).read(callHistoryProvider).requireValue.calls)
        call.callId,
    ];

    Future<void> swipe(WidgetTester tester, String id) async {
      await tester.drag(swipeable(id), const Offset(-600, 0));
      await tester.pumpAndSettle();
    }

    Future<void> menu(WidgetTester tester, String name, String choice) async {
      await tester.longPress(find.text(name).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
    }

    testWidgets('a call is swiped away after asking, for the user only', (
      tester,
    ) async {
      final calls = serving();
      await openCalls(tester, calls);
      await swipe(tester, 'k1');
      expect(find.text('Delete this call?'), findsOneWidget);
      expect(
        find.text('Deleted from all your devices. Others still have it.'),
        findsOneWidget,
      );
      // Not yet: it comes back.
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(swipeable('k1'), findsOneWidget);
      expect(calls.deletes, isEmpty);

      await swipe(tester, 'k1');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(calls.deletes, [
        ['k1'],
      ]);
      expect(swipeable('k1'), findsNothing);
      expect(listed(tester), ['n1', 'k2', 'r1']);
      expect(find.byType(SnackBar), findsNothing);

      // It isn't on the server's list again.
      await _container(tester).read(callHistoryProvider.notifier).refresh();
      await tester.pumpAndSettle();
      expect(listed(tester), ['n1', 'k2', 'r1']);

      // One that couldn't be deleted comes back where it was.
      calls.deleteError = const ApiException("Can't reach ChatWBee.");
      await swipe(tester, 'k2');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(listed(tester), ['n1', 'k2', 'r1']);
      expect(
        find.text("1 call couldn't be deleted. Try again."),
        findsOneWidget,
      );
      expect(bar, findsNothing); // nothing was being chosen

      // And again.
      await tester.drag(
        find.byKey(const ValueKey('call-k2-1')),
        const Offset(-600, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(listed(tester), ['n1', 'k2', 'r1']);
      calls.deleteError = null;
      await tester.drag(
        find.byKey(const ValueKey('call-k2-2')),
        const Offset(-600, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(listed(tester), ['n1', 'r1']);
    });

    testWidgets("a call's menu deletes it, or starts choosing several, "
        'deleted in one request after asking', (tester) async {
      final calls = serving();
      await openCalls(tester, calls);
      await tester.longPress(find.text('Nimali Perera'));
      await tester.pumpAndSettle();
      expect(find.text('Select'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this call?'), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(calls.deletes, [
        ['n1'],
      ]);
      expect(find.text('Nimali Perera'), findsNothing);

      await menu(tester, 'Ruwan Jayasinghe', 'Select');
      expect(bar, findsOneWidget);
      expect(counted(tester), '1 selected');
      expect(ticked(tester, 'r1'), isTrue);
      expect(ticked(tester, 'k1'), isFalse);
      expect(find.byTooltip('Voice call'), findsNothing);
      expect(swipeable('r1'), findsNothing); // no swiping meanwhile

      // Anywhere on the row: its name, its picture, its tick.
      await tester.tap(row('k2'));
      await tester.pumpAndSettle();
      expect(counted(tester), '2 selected');
      await tester.tap(
        find.descendant(of: row('k1'), matching: find.byType(Avatar)),
      );
      await tester.pumpAndSettle();
      expect(counted(tester), '3 selected');
      expect(find.byType(Dialog), findsNothing); // no picture opened
      await tester.tap(tick('k1'));
      await tester.pumpAndSettle();
      expect(counted(tester), '2 selected');
      expect(ticked(tester, 'k1'), isFalse);
      Color? tint(String id) => tester.widget<ListTile>(row(id)).tileColor;
      expect(tint('k1'), isNull);
      expect(tint('k2'), isNotNull);
      // A long press ticks too, without the menu.
      await tester.longPress(row('k1'));
      await tester.pumpAndSettle();
      expect(find.text('Select'), findsNothing);
      expect(counted(tester), '3 selected');
      expect(selectAll, findsOneWidget);
      expect(tester.widget<TextButton>(selectAll).onPressed, isNull);

      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('Delete 3 calls?'), findsOneWidget);
      expect(
        find.text('Deleted from all your devices. Others still have them.'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Cancel').last);
      await tester.pumpAndSettle();
      expect(calls.deletes, hasLength(1));
      expect(counted(tester), '3 selected');

      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(calls.deletes.last, ['k1', 'k2', 'r1']);
      expect(bar, findsNothing);
      expect(find.text('No calls yet'), findsOneWidget);
    });

    testWidgets('none ticked, there is nothing to delete', (tester) async {
      await openCalls(tester, serving());
      await menu(tester, 'Ruwan Jayasinghe', 'Select');
      await tester.tap(row('r1'));
      await tester.pumpAndSettle();
      expect(counted(tester), '0 selected');
      expect(tester.widget<IconButton>(deleteButton).onPressed, isNull);
      await tester.tap(selectAll);
      await tester.pumpAndSettle();
      expect(counted(tester), '4 selected');
      expect(tester.widget<IconButton>(deleteButton).onPressed, isNotNull);
    });

    testWidgets('Cancel and Back leave choosing without deleting', (
      tester,
    ) async {
      final calls = serving();
      await openCalls(tester, calls);
      await menu(tester, 'Ruwan Jayasinghe', 'Select');
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      expect(tick('r1'), findsNothing);
      expect(find.byTooltip('Voice call'), findsNWidgets(4));

      await menu(tester, 'Nimali Perera', 'Select');
      await tester.binding.handlePopRoute(); // Android's back
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      expect(find.text('Nimali Perera'), findsOneWidget);
      expect(calls.deletes, isEmpty);
      // Choosing again starts afresh.
      await menu(tester, 'Ruwan Jayasinghe', 'Select');
      expect(counted(tester), '1 selected');
      expect(ticked(tester, 'n1'), isFalse);
    });

    testWidgets('a search by name finds calls; "Select all" takes only those '
        'found', (tester) async {
      final calls = serving();
      await openCalls(tester, calls);
      final search = find.byKey(const ValueKey('calls-search'));
      await tester.enterText(search, 'KASUN'); // any case
      await tester.pumpAndSettle();
      expect(find.text('Kasun Silva'), findsNWidgets(2));
      expect(find.text('Nimali Perera'), findsNothing);
      expect(find.text('Ruwan Jayasinghe'), findsNothing);

      await menu(tester, 'Kasun Silva', 'Select');
      expect(counted(tester), '1 selected');
      await tester.tap(selectAll);
      await tester.pumpAndSettle();
      expect(counted(tester), '2 selected');
      expect(tester.widget<TextButton>(selectAll).onPressed, isNull);

      // The search changes; what's ticked stays ticked.
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Nimali Perera'), findsOneWidget);
      expect(ticked(tester, 'n1'), isFalse);
      expect(ticked(tester, 'k2'), isTrue);
      expect(counted(tester), '2 selected');
      expect(tester.widget<TextButton>(selectAll).onPressed, isNotNull);
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('Delete 2 calls?'), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(calls.deletes, [
        ['k1', 'k2'],
      ]);

      await tester.enterText(search, 'Dilini');
      await tester.pumpAndSettle();
      expect(find.text('No calls found'), findsOneWidget);
      expect(find.text('No calls with "Dilini".'), findsOneWidget);
    });

    testWidgets('a search looks through older calls too', (tester) async {
      final calls = FakeCallsRepository()
        ..historyPage = 2
        ..recent = [
          for (var i = 1; i <= 6; i++) call('c$i', 'Caller $i', i * 10),
          call('d1', 'Dilini Fernando', 100),
        ];
      await openCalls(tester, calls);
      expect(find.text('Caller 1'), findsOneWidget);
      expect(find.text('Dilini Fernando'), findsNothing);
      final asked = calls.historyAsked;

      calls.olderError = const ApiException("Can't reach ChatWBee.");
      final search = find.byKey(const ValueKey('calls-search'));
      await tester.enterText(search, 'dilini');
      await tester.pumpAndSettle();
      expect(calls.historyAsked, asked + 1);
      expect(find.text('Dilini Fernando'), findsNothing);
      final again = find.widgetWithText(TextButton, 'Search older calls');
      expect(again, findsOneWidget);

      calls.olderError = null;
      await tester.tap(again);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Dilini Fernando'), findsOneWidget);
      expect(calls.historyAsked, asked + 4); // a page at a time, to the end
      expect(again, findsNothing);
    });

    testWidgets("those that couldn't be deleted come back, still ticked; "
        'more than 200 go in several requests', (tester) async {
      final calls = FakeCallsRepository()
        ..recent = [for (var i = 1; i <= 250; i++) call('c$i', 'Caller $i', i)]
        ..failDeletesWith.add('c210');
      await openCalls(tester, calls);
      await menu(tester, 'Caller 1', 'Select');
      await tester.tap(selectAll);
      await tester.pumpAndSettle();
      expect(counted(tester), '250 selected');
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('Delete 250 calls?'), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(calls.deletes.map((ids) => ids.length), [200, 50]);
      expect(listed(tester), [for (var i = 201; i <= 250; i++) 'c$i']);
      expect(
        find.text("50 calls couldn't be deleted. Try again."),
        findsOneWidget,
      );
      expect(counted(tester), '50 selected');
      expect(ticked(tester, 'c201'), isTrue);

      calls.failDeletesWith.clear();
      await tester.tap(deleteButton);
      await tester.pumpAndSettle();
      expect(find.text('Delete 50 calls?'), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(calls.deletes.last, hasLength(50));
      expect(bar, findsNothing);
      expect(find.text('No calls yet'), findsOneWidget);
    });

    testWidgets('one being deleted stays gone when the list is read again '
        'meanwhile', (tester) async {
      final calls = serving()..deleteHeld = Completer<void>();
      await openCalls(tester, calls);
      await swipe(tester, 'k1');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(swipeable('k1'), findsNothing);

      // The server still has it.
      await _container(tester).read(callHistoryProvider.notifier).refresh();
      await tester.pumpAndSettle();
      expect(listed(tester), ['n1', 'k2', 'r1']);
      calls.deleteHeld!.complete();
      await tester.pumpAndSettle();
      expect(listed(tester), ['n1', 'k2', 'r1']);
    });

    testWidgets('one being deleted that moved to an older page stays gone', (
      tester,
    ) async {
      final calls = serving()
        ..historyPage = 2
        ..deleteHeld = Completer<void>();
      await openCalls(tester, calls);
      expect(listed(tester), ['k1', 'n1']);
      final notifier = _container(tester).read(callHistoryProvider.notifier);
      unawaited(notifier.delete(['n1']));
      // A new call pushes it onto the next page, still on the server.
      calls.recent = [call('x1', 'Dilini Fernando', 1), ...calls.recent];
      await notifier.refresh();
      expect(listed(tester), ['x1', 'k1']);
      await notifier.loadMore();
      await tester.pump();
      expect(listed(tester), ['x1', 'k1', 'k2']);
      calls.deleteHeld!.complete();
      await tester.pump();
    });

    testWidgets('a call that joins the list while older ones load stays', (
      tester,
    ) async {
      final calls = serving()
        ..historyPage = 2
        ..olderHeld = Completer<void>();
      await openCalls(tester, calls);
      final notifier = _container(tester).read(callHistoryProvider.notifier);
      final older = notifier.loadMore();
      calls.recent = [call('x1', 'Dilini Fernando', 1), ...calls.recent];
      final refreshed = notifier.refresh();
      await tester.pump();
      calls.olderHeld!.complete();
      await older;
      await refreshed;
      await tester.pump();
      expect(listed(tester).first, 'x1');
      expect(listed(tester), containsAllInOrder(['x1', 'k1']));
    });

    testWidgets('older calls loaded meanwhile leave out one being deleted', (
      tester,
    ) async {
      final calls = serving()
        ..historyPage = 2
        ..deleteHeld = Completer<void>();
      await openCalls(tester, calls);
      expect(listed(tester), ['k1', 'n1']);
      final notifier = _container(tester).read(callHistoryProvider.notifier);
      final older = notifier.loadMore();
      unawaited(notifier.delete(['k1']));
      await older;
      await tester.pump();
      expect(listed(tester), ['n1', 'k2', 'r1']);
      calls.deleteHeld!.complete();
      await tester.pumpAndSettle();
      expect(listed(tester), ['n1', 'k2', 'r1']);
    });
  });

  group("a calm notice while ChatWBee can't be reached "
      '(MOBILE_INTEGRATION §15)', () {
    final notice = find.byKey(const ValueKey('connection-notice'));
    // Also the frame it comes in, before it has grown.
    final coming = find.byKey(
      const ValueKey('connection-notice'),
      skipOffstage: false,
    );
    const trying = 'Trying to reconnect…';
    const byItself = 'It will update by itself when the connection is back';
    const noAnswer = ApiException(
      "Can't reach ChatWBee. Check your internet connection.",
    );
    final spinner = find.byType(CircularProgressIndicator);

    /// Past Riverpod's own tries of what failed.
    Future<void> givenUp(WidgetTester tester) async {
      await tester.pump(const Duration(minutes: 2));
      await tester.pump(const Duration(milliseconds: 500));
    }

    /// No answers from now on, until [line] is up again.
    Future<void> cut(WidgetTester tester, _Line line) async {
      line.down = true;
      unawaited(_container(tester).read(noticesProvider.notifier).refresh());
      await tester.pump();
    }

    testWidgets('without answers it shows after 4 seconds; the app tries '
        'again by itself, and it goes once one is answered', (tester) async {
      final line = _Line();
      final chats = DummyChatRepository(DummyChatSource());
      await _pumpApp(tester, api: line.api, chats: chats);
      await _login(tester);
      // Answered again within 4 seconds: nothing to say.
      await cut(tester, line);
      await tester.pump(const Duration(seconds: 2));
      expect(coming, findsNothing);
      line.down = false;
      unawaited(_container(tester).read(noticesProvider.notifier).refresh());
      await tester.pump(const Duration(seconds: 5));
      expect(notice, findsNothing);
      await tester.pump(const Duration(milliseconds: 400)); // the list

      final asked = line.notices;
      await cut(tester, line);
      await tester.pump(const Duration(seconds: 3));
      expect(coming, findsNothing);
      expect(line.notices, asked + 2); // tried again already

      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump(const Duration(milliseconds: 300)); // grown
      expect(notice, findsOneWidget);
      expect(find.text(trying), findsOneWidget);
      expect(find.text(byItself), findsOneWidget);
      expect(find.descendant(of: notice, matching: spinner), findsOneWidget);
      // Calm: not an error.
      final red = Theme.of(tester.element(notice)).colorScheme.error;
      for (final text in tester.widgetList<Text>(
        find.descendant(of: notice, matching: find.byType(Text)),
      )) {
        expect(text.style?.color, isNot(red));
      }

      // Less often as it goes on: after 3, 5, then 10 seconds.
      await tester.pump(const Duration(seconds: 4));
      expect(line.notices, asked + 3);
      await tester.pump(const Duration(seconds: 9));
      expect(line.notices, asked + 3);
      final listed = chats.listsAsked;
      line.down = false;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(line.notices, asked + 4);
      expect(notice, findsNothing);
      // What may not have loaded meanwhile.
      expect(chats.listsAsked, listed + 1);
      // No more tries: the next would have been 20 seconds on.
      await tester.pump(const Duration(seconds: 25));
      expect(line.notices, asked + 4);

      // The next time, after 3 seconds again.
      await cut(tester, line);
      await tester.pump(const Duration(seconds: 3));
      expect(line.notices, asked + 6);
      line.down = false;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(notice, findsNothing);
    });

    testWidgets('with no network it says "You\'re offline", and the network '
        'coming back tries at once', (tester) async {
      final line = _Line();
      final network = StreamController<List<ConnectivityResult>>.broadcast();
      addTearDown(network.close);
      await _pumpApp(tester, api: line.api, network: network.stream);
      await _login(tester);

      network.add([ConnectivityResult.none]);
      line.down = true;
      await tester.pump(const Duration(seconds: 3));
      expect(notice, findsNothing);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump(const Duration(milliseconds: 300)); // grown
      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text(byItself), findsOneWidget);
      expect(
        find.descendant(
          of: notice,
          matching: find.byIcon(Icons.wifi_off_rounded),
        ),
        findsOneWidget,
      );
      expect(find.text(trying), findsNothing);
      // Still none.
      network.add([ConnectivityResult.none]);
      await tester.pump();
      expect(find.text("You're offline"), findsOneWidget);

      final asked = line.notices;
      line.down = false;
      network.add([ConnectivityResult.wifi]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(line.notices, asked + 1);
      expect(notice, findsNothing);

      // No answers first; then no network either.
      await cut(tester, line);
      await tester.pump(const Duration(milliseconds: 4100));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(trying), findsOneWidget);
      network.add([ConnectivityResult.none]);
      await tester.pump();
      expect(find.text("You're offline"), findsOneWidget);
      // A network again, but no answer yet: no longer offline.
      line.held = Completer<void>();
      network.add([ConnectivityResult.mobile]);
      await tester.pump();
      expect(find.text(trying), findsOneWidget);
      line.held!.complete();
      line.held = null;
      await tester.pump();
      expect(find.text(trying), findsOneWidget);
      line.down = false;
      await tester.pump(const Duration(seconds: 30));
      await tester.pump(const Duration(milliseconds: 300));
      expect(notice, findsNothing);

      // The phone not saying what it has isn't "offline".
      line.held = Completer<void>();
      network.add(const []);
      await tester.pump(const Duration(seconds: 5));
      expect(coming, findsNothing);
      line.held!.complete();
      await tester.pump();
    });

    testWidgets('a chat that could not be opened shows no error, and opens '
        'by itself', (tester) async {
      final line = _Line();
      final chats = _Unanswered()..messagesError = noAnswer;
      await _pumpApp(tester, api: line.api, chats: chats);
      await _login(tester);
      await tester.tap(find.text('Kasun Silva').last);
      await tester.pump();
      await givenUp(tester);
      final inChat = find.byType(ChatScreen);
      expect(find.textContaining("Can't reach"), findsNothing);
      expect(find.text('Try again'), findsNothing);
      expect(find.descendant(of: inChat, matching: spinner), findsOneWidget);

      await cut(tester, line);
      await tester.pump(const Duration(milliseconds: 4100));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.descendant(of: inChat, matching: notice), findsOneWidget);
      chats.messagesError = null;
      line.down = false;
      await tester.pump(const Duration(seconds: 4)); // tried again
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Machan, match eka balanna enawada?'), findsOneWidget);
      expect(notice, findsNothing);
    });

    testWidgets('an error the server answered still says so', (tester) async {
      final chats = _Unanswered()
        ..messagesError = const ApiException(
          'Something went wrong (500).',
          statusCode: 500,
        );
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(find.text('Kasun Silva').last);
      await tester.pump();
      await givenUp(tester);
      expect(find.text('Something went wrong (500).'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets("the chat list that couldn't load shows no error, and loads "
        'by itself', (tester) async {
      final line = _Line();
      final chats = _Unanswered();
      await _pumpApp(tester, api: line.api, chats: chats);
      await _login(tester);
      chats.listError = noAnswer;
      _container(tester).invalidate(chatsProvider);
      await tester.pump();
      await givenUp(tester);
      expect(find.text('Chats load karanna bari una'), findsNothing);
      expect(find.text('Retry'), findsNothing);
      expect(find.text('Kasun Silva'), findsNothing);

      await cut(tester, line);
      await tester.pump(const Duration(milliseconds: 4100));
      await tester.pump(const Duration(milliseconds: 300));
      expect(notice, findsOneWidget);
      chats.listError = null;
      line.down = false;
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Kasun Silva'), findsWidgets);
      expect(notice, findsNothing);
    });

    testWidgets("calls that couldn't load show no error, and load by "
        'themselves', (tester) async {
      final line = _Line();
      final calls = FakeCallsRepository()
        ..historyError = noAnswer
        ..recent = [
          CallLogEntry(
            callId: 'k1',
            chatId: 'c2',
            time: DateTime.now(),
            others: const [User(id: '2', name: 'Kasun Silva')],
          ),
        ];
      await _pumpApp(tester, api: line.api, calls: calls);
      await _login(tester);
      await tester.tap(find.text('Calls'));
      await tester.pump();
      await givenUp(tester);
      expect(find.text("Couldn't load your calls"), findsNothing);
      expect(spinner, findsOneWidget);

      await cut(tester, line);
      await tester.pump(const Duration(milliseconds: 4100));
      await tester.pump(const Duration(milliseconds: 300));
      expect(notice, findsOneWidget);
      calls.historyError = null;
      line.down = false;
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Kasun Silva'), findsOneWidget);
    });

    testWidgets("statuses that couldn't load show no error, and load by "
        'themselves', (tester) async {
      final line = _Line()..down = true;
      await _pumpApp(tester, api: line.api);
      await _login(tester);
      await tester.tap(find.text('Status'));
      await tester.pump();
      await givenUp(tester);
      expect(find.text("Couldn't load statuses"), findsNothing);
      expect(find.text('My status'), findsNothing);
      expect(notice, findsOneWidget);

      line.down = false;
      await tester.pump(const Duration(seconds: 30));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('My status'), findsOneWidget);
      expect(notice, findsNothing);
    });

    testWidgets("an app that can't start says so, and keeps trying", (
      tester,
    ) async {
      final auth = FakeAuthRepository.signedIn(pin: '4821')
        ..restoreError = noAnswer;
      await _pumpApp(tester, auth: auth);
      await tester.pump();
      const cant = "Can't connect right now";
      expect(find.text(cant), findsOneWidget);
      expect(
        find.text(
          'Check your internet connection. ChatWBee keeps trying '
          'by itself.',
        ),
        findsOneWidget,
      );
      final tries = auth.restores;

      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(auth.restores, tries + 1);
      expect(find.text(cant), findsOneWidget); // while it tries, too
      await tester.pump(const Duration(seconds: 5));
      expect(auth.restores, tries + 2);
      expect(find.text(cant), findsOneWidget);

      // One try at a time, however long it takes.
      auth.restoreHeld = Completer<void>();
      await tester.pump(const Duration(seconds: 5));
      expect(auth.restores, tries + 3);
      await tester.pump(const Duration(seconds: 5));
      expect(auth.restores, tries + 3);
      auth.restoreHeld!.complete();
      auth.restoreHeld = null;
      await tester.pump();

      auth.restoreError = null;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text(cant), findsNothing);
      await _enterCode(tester, '4821');
      expect(find.text('Kasun Silva'), findsWidgets);
    });

    testWidgets('anything else on the way is a sign-in again', (tester) async {
      final auth = FakeAuthRepository.signedIn(pin: '4821')
        ..restoreError = StateError('broken');
      await _pumpApp(tester, auth: auth);
      await tester.pumpAndSettle();
      expect(find.text("Can't connect right now"), findsNothing);
      expect(find.byType(TextField), findsOneWidget); // the phone number
    });
  });

  group('statuses', () {
    Future<void> login(
      WidgetTester tester,
      FakeStatusServer server, {
      AddressBook? addressBook,
    }) async {
      await _pumpApp(
        tester,
        api: ApiClient(httpClient: server.client),
        addressBook: addressBook,
      );
      await _login(tester);
    }

    Future<void> openTab(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(NavigationDestination, 'Status'));
      await tester.pumpAndSettle();
    }

    // Not pumpAndSettle while one plays: it would play them all.
    Future<void> wait(WidgetTester tester, Duration time) async {
      await tester.pump(time);
      await tester.pump();
    }

    const opened = Duration(milliseconds: 500);
    // A little over: one is done only once its time is past.
    final shown = StatusViewerScreen.showFor + const Duration(milliseconds: 50);

    testWidgets('new updates come first, play one after another and are '
        'marked seen once', (tester) async {
      final server = FakeStatusServer(
        people: [
          FakeStatusServer.person('2', 'Kasun Silva', [
            FakeStatusServer.text(
              'k1',
              'Morning run',
              userId: '2',
              ago: const Duration(hours: 2),
            ),
            FakeStatusServer.text('k2', 'Back home', userId: '2'),
          ]),
          FakeStatusServer.person('1', 'Nimali Perera', [
            FakeStatusServer.text('n1', 'Old news', userId: '1', viewed: true),
          ]),
        ],
      );
      await login(tester, server);
      await openTab(tester);
      expect(find.text('My status'), findsOneWidget);
      expect(find.text('Tap to add a status update'), findsOneWidget);
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('RECENT UPDATES'), lessThan(top('Kasun Silva')));
      expect(top('Kasun Silva'), lessThan(top('VIEWED UPDATES')));
      expect(top('VIEWED UPDATES'), lessThan(top('Nimali Perera')));

      await tester.tap(find.text('Kasun Silva'));
      await wait(tester, opened);
      expect(find.text('Morning run'), findsOneWidget);
      expect(server.requests, contains('POST /statuses/k1/view'));
      await wait(tester, shown);
      expect(find.text('Back home'), findsOneWidget);
      expect(server.requests, contains('POST /statuses/k2/view'));

      // Tap the left for the one before, which doesn't count again.
      await tester.tapAt(const Offset(40, 400));
      await wait(tester, opened);
      expect(find.text('Morning run'), findsOneWidget);
      await wait(tester, shown);
      await wait(tester, shown);
      await tester.pumpAndSettle();
      expect(find.byType(StatusViewerScreen), findsNothing);
      expect(
        server.requests.where((request) => request.endsWith('/view')),
        hasLength(2),
      );
      // All seen: further down now.
      expect(find.text('RECENT UPDATES'), findsNothing);
      expect(top('VIEWED UPDATES'), lessThan(top('Kasun Silva')));
    });

    testWidgets("a reply's quote plays the status it answers while it's "
        'there', (tester) async {
      final server = FakeStatusServer(
        mine: [FakeStatusServer.text('my1', 'My news')],
        people: [
          FakeStatusServer.person('2', 'Kasun Silva', [
            FakeStatusServer.text(
              'k1',
              'Morning run',
              userId: '2',
              ago: const Duration(hours: 2),
            ),
            FakeStatusServer.text('k2', 'Back home', userId: '2'),
          ]),
        ],
      );
      var cursor = 0;
      Message reply(String text, StatusReply status, {bool isMe = true}) =>
          Message(
            id: 'r${++cursor}',
            text: text,
            time: DateTime.now().subtract(Duration(minutes: 10 - cursor)),
            isMe: isMe,
            senderId: isMe ? null : '2',
            cursor: cursor,
            statusReply: status,
          );
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(
          const Chat(
            id: 'c2',
            user: User(id: '2', name: 'Kasun'),
          ),
          [
            reply(
              'Welcome back!',
              StatusReply(statusId: 'k2', ownerId: '2', text: 'Home again'),
            ),
            reply(
              'So fast',
              StatusReply(statusId: 'gone', ownerId: '2', text: 'Old run'),
            ),
            reply(
              'Nice one',
              StatusReply(
                statusId: 'my1',
                ownerId: '+94771234567',
                text: 'Mine',
              ),
              isMe: false,
            ),
          ],
        );
      await _pumpApp(
        tester,
        api: ApiClient(httpClient: server.client),
        chats: chats,
      );
      await _login(tester);
      await tester.tap(find.text('Kasun').last);
      await tester.pumpAndSettle();

      // That one, not their first one not seen yet.
      await tester.tap(find.text('Home again'));
      await wait(tester, opened);
      expect(find.byType(StatusViewerScreen), findsOneWidget);
      expect(find.text('Back home'), findsOneWidget);
      expect(find.text('Morning run'), findsNothing);
      expect(server.requests, contains('POST /statuses/k2/view'));
      expect(server.requests, isNot(contains('POST /statuses/k1/view')));
      // Their last one: then back to the chat.
      await wait(tester, shown);
      await tester.pumpAndSettle();
      expect(find.byType(StatusViewerScreen), findsNothing);
      expect(find.text('Welcome back!'), findsOneWidget);

      // Gone: the server is asked again, in case it's newer than the list.
      final asked = server.requests.where((r) => r == 'GET /statuses').length;
      await tester.tap(find.text('Old run'));
      await tester.pumpAndSettle();
      expect(find.byType(StatusViewerScreen), findsNothing);
      expect(find.text('This status is no longer available.'), findsOneWidget);
      expect(
        server.requests.where((r) => r == 'GET /statuses'),
        hasLength(asked + 1),
      );

      // The user's own, with who saw it.
      await tester.tap(find.text('Mine'));
      await wait(tester, opened);
      expect(find.byType(StatusViewerScreen), findsOneWidget);
      expect(find.text('My news'), findsOneWidget);
      expect(find.byTooltip('Delete'), findsOneWidget);
      await wait(tester, shown);
      await tester.pumpAndSettle();
    });

    /// Pulls the home screen's list down by [by] with a finger.
    Future<void> pullDown(WidgetTester tester, {double by = 160}) async {
      await tester.timedDragFrom(
        const Offset(200, 300),
        Offset(0, by),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
    }

    final onHome = find.text('STATUS');

    /// Not tall enough for all the chats.
    Future<void> shortScreen(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1170, 1650);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'the home screen shows them only once it is pulled down',
      (tester) async {
        await login(tester, FakeStatusServer());
        await shortScreen(tester);
        expect(onHome, findsNothing);
        expect(find.text('My status'), findsNothing);
        expect(find.text('Kasun Silva'), findsOneWidget);

        // Scrolling the chats up and back, or a little pull, isn't asking
        // for them.
        double title() => tester
            .getTopLeft(find.text('ChatWBee', skipOffstage: false).first)
            .dy;
        final top = title();
        await pullDown(tester, by: -100);
        expect(title(), lessThan(top));
        expect(onHome, findsNothing);
        await pullDown(tester, by: 100);
        await pullDown(tester, by: 30);
        expect(title(), top);
        expect(onHome, findsNothing);

        await pullDown(tester);
        expect(onHome, findsOneWidget);
        expect(find.text('My status'), findsOneWidget);
        await pullDown(tester); // again: they stay
        expect(onHome, findsOneWidget);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );

    testWidgets('they are away again after a chat or another tab, but not '
        'after a menu', (tester) async {
      await login(tester, FakeStatusServer());
      await pullDown(tester);
      await tester.longPress(find.text('Kasun Silva'));
      await tester.pumpAndSettle();
      expect(find.text('Hide chat'), findsOneWidget);
      await tester.tapAt(const Offset(200, 40));
      await tester.pumpAndSettle();
      expect(onHome, findsOneWidget);

      await tester.tap(find.text('Kasun Silva'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Kasun Silva'), findsOneWidget);
      expect(onHome, findsNothing);

      await pullDown(tester);
      expect(onHome, findsOneWidget);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Chats'));
      await tester.pumpAndSettle();
      expect(onHome, findsOneWidget); // already there
      await tester.tap(find.widgetWithText(NavigationDestination, 'Calls'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, 'Chats'));
      await tester.pumpAndSettle();
      expect(onHome, findsNothing);
    });

    testWidgets('scrolled past, they go without moving the chats', (
      tester,
    ) async {
      await login(tester, FakeStatusServer());
      await shortScreen(tester);
      await pullDown(tester);
      expect(onHome, findsOneWidget);

      final chats = find.byType(ChatTile, skipOffstage: false);
      final finger = await tester.startGesture(const Offset(200, 400));
      for (var i = 0; i < 40; i++) {
        await finger.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(seconds: 1)); // held still: no fling
      expect(find.text('STATUS', skipOffstage: false), findsOneWidget);
      final before = tester.getTopLeft(chats.last).dy;
      await finger.up();
      await tester.pumpAndSettle();
      expect(find.text('STATUS', skipOffstage: false), findsNothing);
      expect(tester.getTopLeft(chats.last).dy, before);
    });

    testWidgets('a quick pull, let go before they come in, shows them too', (
      tester,
    ) async {
      await login(tester, FakeStatusServer());
      await tester.dragFrom(const Offset(200, 300), const Offset(0, 160));
      await tester.pumpAndSettle();
      expect(onHome, findsOneWidget);
    });

    testWidgets('while there are any, a few show small in the header till '
        'the list is pulled down', (tester) async {
      final server = FakeStatusServer();
      await login(tester, server);
      final peek = find.byTooltip('Show statuses');
      expect(peek, findsNothing); // there are none
      List<String> names() => [
        for (final ring in tester.widgetList<StatusRing>(
          find.descendant(of: peek, matching: find.byType(StatusRing)),
        ))
          ring.user.name,
      ];
      Future<void> read() async {
        await _container(tester).read(statusesProvider.notifier).refresh();
        await tester.pumpAndSettle();
      }

      // The user's own.
      server.mine = [FakeStatusServer.text('m1', 'Hello there')];
      await read();
      expect(names(), ['Demo User']);

      // Not seen yet first, at most three, the first over the others.
      server.people = [
        for (final (i, name) in ['Ann', 'Ben', 'Cara', 'Dan'].indexed)
          FakeStatusServer.person('+9477000000$i', name, [
            FakeStatusServer.text(
              's$i',
              'News',
              userId: '+9477000000$i',
              viewed: i < 2,
              ago: Duration(minutes: i + 1),
            ),
          ]),
      ];
      await read();
      expect(names(), ['Ann', 'Dan', 'Cara']);
      final rings = tester
          .widgetList<StatusRing>(
            find.descendant(of: peek, matching: find.byType(StatusRing)),
          )
          .toList();
      expect(
        [for (final ring in rings) ring.seen],
        [
          [true],
          [false],
          [false],
        ],
      );
      expect(onHome, findsNothing);

      // Pulled down: all of them, not small any more.
      await pullDown(tester);
      expect(onHome, findsOneWidget);
      expect(peek, findsNothing);
      expect(find.text('Dan'), findsOneWidget);

      // Away and back: small again. A tap shows them too.
      await tester.tap(find.widgetWithText(NavigationDestination, 'Calls'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, 'Chats'));
      await tester.pumpAndSettle();
      expect(onHome, findsNothing);
      await tester.tap(peek);
      await tester.pumpAndSettle();
      expect(onHome, findsOneWidget);
      expect(peek, findsNothing);
    });

    testWidgets('a search leaves them out', (tester) async {
      await login(
        tester,
        FakeStatusServer(mine: [FakeStatusServer.text('m1', 'Hello there')]),
      );
      expect(find.byTooltip('Show statuses'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'kasun');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Show statuses'), findsNothing);
      await pullDown(tester);
      expect(onHome, findsNothing);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(onHome, findsNothing);
      await pullDown(tester);
      expect(onHome, findsOneWidget);
    });

    testWidgets('the home screen shows statuses where "Active now" was', (
      tester,
    ) async {
      final server = FakeStatusServer(
        people: [
          FakeStatusServer.person('+94770000001', 'Ann Fernando', [
            FakeStatusServer.text(
              'a1',
              'Old news',
              userId: '+94770000001',
              viewed: true,
              ago: const Duration(minutes: 5),
            ),
          ]),
          FakeStatusServer.person('2', 'Kasun Silva', [
            FakeStatusServer.text('k1', 'Morning run', userId: '2'),
          ]),
        ],
      );
      await login(tester, server);
      expect(find.text('ACTIVE NOW'), findsNothing);
      await pullDown(tester);
      expect(find.text('STATUS'), findsOneWidget);
      expect(find.text('My status'), findsOneWidget);
      // Online, but with no status: not there.
      expect(find.text('Nimali'), findsNothing);
      // Not seen yet first.
      double left(String text) => tester.getTopLeft(find.text(text)).dx;
      expect(left('My status'), lessThan(left('Kasun')));
      expect(left('Kasun'), lessThan(left('Ann')));

      await tester.tap(find.text('Kasun'));
      await wait(tester, opened);
      expect(find.text('Morning run'), findsOneWidget);
      await wait(tester, shown);
      expect(find.text('Old news'), findsOneWidget); // then the next one's
      await wait(tester, shown);
      await tester.pumpAndSettle();
      expect(_homeTitle, findsOneWidget);
      expect(server.requests, contains('POST /statuses/k1/view'));
      expect(find.text('STATUS'), findsOneWidget); // back where they were

      // None of their own yet: what to post.
      await tester.tap(find.text('My status'));
      await tester.pumpAndSettle();
      expect(find.text('Text'), findsOneWidget);
      expect(find.text('Camera'), findsOneWidget);
      expect(find.text('Gallery'), findsOneWidget);
    });

    testWidgets('posting asks to read contacts, and says why if not '
        'allowed', (tester) async {
      final addressBook = _FakeAddressBook(const [], allowed: false);
      await login(tester, FakeStatusServer(), addressBook: addressBook);
      await openTab(tester);
      await tester.tap(find.byTooltip('Text status'));
      await tester.pumpAndSettle();
      expect(addressBook.asked, 1);
      expect(
        find.textContaining('Only your contacts see your status'),
        findsOneWidget,
      );
      expect(find.text(statusNotice), findsOneWidget); // the composer opened
    });

    testWidgets('posting a text status, seeing who saw it and deleting it', (
      tester,
    ) async {
      final server = FakeStatusServer();
      await login(tester, server);
      await openTab(tester);
      await tester.tap(find.byTooltip('Text status'));
      await tester.pumpAndSettle();
      expect(find.text(statusNotice), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Hello *world*');
      await tester.tap(find.byKey(const ValueKey('status-colour-2')));
      await tester.pump();
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold).last).backgroundColor,
        const Color(0xFF5B6EE1),
      );
      TextStyle typed() =>
          tester.widget<TextField>(find.byType(TextField)).style!;
      expect(typed().fontFamily, isNot('cursive')); // modern till chosen
      await tester.tap(find.byKey(const ValueKey('status-font-cursive')));
      await tester.pump();
      expect(typed().fontFamily, 'cursive');
      expect(typed().fontFamilyFallback, contains('Snell Roundhand'));
      // A look instead of the colour: its own colour is the fallback.
      final sunset = find.byKey(const ValueKey('status-look-sunset'));
      await tester.scrollUntilVisible(
        sunset,
        200,
        scrollable: find
            .ancestor(
              of: find.byKey(const ValueKey('status-colour-0')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(sunset);
      await tester.pump();
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold).last).backgroundColor,
        Color(StatusLook.sunset.fallback),
      );
      expect(typed().shadows, statusTextShadows);
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(jsonDecode(server.posted.single), {
        'text': 'Hello *world*',
        'backgroundColor': '#E8505B',
        'font': 'cursive',
        'background': 'sunset',
      });
      expect(find.text('Just now'), findsOneWidget);

      server.viewers['new-0'] = [
        {
          'userId': '2',
          'name': 'Kasun Silva',
          'viewedAt': clock.now().toUtc().toIso8601String(),
        },
      ];
      await tester.tap(find.text('My status'));
      await wait(tester, opened);
      expect(find.text('Hello world'), findsOneWidget); // without the stars
      expect(
        tester.widget<Text>(find.text('Hello world')).style!.fontFamily,
        'cursive',
      );
      expect(server.requests.where((r) => r.endsWith('/view')), isEmpty);

      // Paused while the list is open.
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Viewed by 1'), findsOneWidget);
      expect(find.text('Kasun Silva'), findsOneWidget);
      await tester.tapAt(const Offset(40, 100));
      await tester.pump(); // it closes from the next frame
      await wait(tester, opened);
      expect(find.text('Viewed by 1'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(StatusViewerScreen),
          matching: find.text('1'), // seen by one
        ),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(server.requests, contains('DELETE /statuses/new-0'));
      expect(find.byType(StatusViewerScreen), findsNothing);
      expect(find.text('Tap to add a status update'), findsOneWidget);
    });

    testWidgets('a link in a status shows a preview and opens in the '
        'browser', (tester) async {
      final server = FakeStatusServer(
        people: [
          FakeStatusServer.person('2', 'Kasun Silva', [
            FakeStatusServer.text(
              'k1',
              'New menu at https://ballys.lk/menu_2026 today',
              userId: '2',
            ),
          ]),
        ],
      );
      final asked = <String>[];
      final launched = <Uri>[];
      final previews = LinkPreviews(
        api: ApiClient(
          httpClient: MockClient((request) async {
            expect(request.url.path, '/api/link-preview');
            asked.add(request.url.queryParameters['url']!);
            return http.Response(
              jsonEncode({
                'success': true,
                'preview': {
                  'title': 'Ballys menu',
                  'description': 'Food & drinks',
                  'image': null,
                  'siteName': null,
                },
              }),
              200,
            );
          }),
        )..token = 'session',
        client: MockClient((_) async => fail('not the website')),
      );
      await _pumpApp(
        tester,
        api: ApiClient(httpClient: server.client),
        overrides: [
          linkPreviewsProvider.overrideWithValue(previews),
          linkOpenerProvider.overrideWithValue((url) async {
            launched.add(url);
            return true;
          }),
        ],
      );
      await _login(tester);
      await openTab(tester);
      await tester.tap(find.text('Kasun Silva'));
      await wait(tester, opened);
      // The "_" in the link is part of it, not formatting.
      expect(
        find.text('New menu at https://ballys.lk/menu_2026 today'),
        findsOneWidget,
      );
      expect(find.text('Ballys menu'), findsOneWidget);
      expect(find.text('Food & drinks'), findsOneWidget);
      expect(find.text('ballys.lk'), findsOneWidget);
      expect(asked, ['https://ballys.lk/menu_2026']);

      await tester.tap(find.byKey(const ValueKey('link-preview')));
      await tester.pump();
      expect(launched, [Uri.parse('https://ballys.lk/menu_2026')]);
      // Paused while the browser is open, and not locked on the way.
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await wait(tester, shown);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await wait(tester, opened);
      expect(find.text('Ballys menu'), findsOneWidget);
      expect(find.text('Enter your 4-digit PIN to log in'), findsNothing);
      // On again once back.
      await wait(tester, shown);
      await tester.pumpAndSettle();
      expect(find.byType(StatusViewerScreen), findsNothing);
    });

    testWidgets('leaving the app while one plays: back at the PIN, not a '
        'black screen', (tester) async {
      final server = FakeStatusServer(
        people: [
          FakeStatusServer.person('2', 'Kasun Silva', [
            FakeStatusServer.text('k1', 'Morning run', userId: '2'),
          ]),
        ],
      );
      await login(tester, server);
      await openTab(tester);
      await tester.tap(find.text('Kasun Silva'));
      await wait(tester, opened);
      expect(find.text('Morning run'), findsOneWidget);

      // Locked on the way, which closes it; its time runs out meanwhile.
      await _leaveAndComeBack(tester, away: shown);
      expect(find.byType(StatusViewerScreen), findsNothing);
      expect(find.text('Enter your 4-digit PIN to log in'), findsOneWidget);
      await _enterCode(tester, '4821');
      expect(find.text('Chats'), findsWidgets);
    });

    testWidgets('dragging a status down closes it; a short drag only pauses '
        'it', (tester) async {
      final server = FakeStatusServer(
        people: [
          FakeStatusServer.person('2', 'Kasun Silva', [
            FakeStatusServer.text('k1', 'Morning run', userId: '2'),
            FakeStatusServer.text('k2', 'Back home', userId: '2'),
          ]),
        ],
      );
      await login(tester, server);
      await openTab(tester);
      await tester.tap(find.text('Kasun Silva'));
      await wait(tester, opened);
      await wait(tester, opened); // Faded in: only it is drawn now.
      final top = tester.getTopLeft(find.text('Morning run')).dy;
      expect(find.text('My status'), findsNothing);

      var finger = await tester.startGesture(const Offset(300, 200));
      await finger.moveBy(const Offset(0, 30));
      await finger.moveBy(const Offset(0, 60));
      await wait(tester, shown * 2);
      // It follows the finger, with the screen under it showing.
      expect(find.text('My status'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Morning run')).dy,
        greaterThan(top + 30),
      );
      await finger.up();
      await tester.pump();
      await wait(tester, opened);
      expect(tester.getTopLeft(find.text('Morning run')).dy, top);
      expect(find.text('My status'), findsNothing);
      // And on it goes.
      await wait(tester, shown);
      expect(find.text('Back home'), findsOneWidget);

      // With the keyboard up, a drag only puts that away.
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.dragFrom(const Offset(300, 200), const Offset(0, 250));
      await wait(tester, opened);
      expect(find.text('Back home'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);

      finger = await tester.startGesture(const Offset(300, 200));
      await finger.moveBy(const Offset(0, 30));
      await finger.moveBy(const Offset(0, 250));
      await tester.pump(const Duration(seconds: 1));
      await finger.up();
      await tester.pumpAndSettle();
      expect(find.byType(StatusViewerScreen), findsNothing);
      expect(find.text('My status'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets("answering a status pauses it and goes to its poster's chat, "
        'which quotes it', (tester) async {
      final server = FakeStatusServer(
        people: [
          FakeStatusServer.person('2', 'Kasun Silva', [
            FakeStatusServer.text('k1', 'Morning run', userId: '2'),
            FakeStatusServer.text('k2', 'Back home', userId: '2'),
          ]),
        ],
      );
      await login(tester, server);
      await openTab(tester);
      await tester.tap(find.text('Kasun Silva'));
      await wait(tester, opened);
      expect(find.byTooltip('Send'), findsNothing);

      await tester.tap(find.byType(TextField));
      await wait(tester, shown * 2);
      expect(find.text('Morning run'), findsOneWidget);
      // A tap puts the keyboard away, and isn't for the next one; what's
      // written keeps the status there.
      await tester.enterText(find.byType(TextField), ' Nice one! ');
      await tester.pump();
      await tester.tapAt(const Offset(300, 300));
      await wait(tester, shown * 2);
      expect(find.text('Morning run'), findsOneWidget);
      expect(find.text(' Nice one! '), findsOneWidget);

      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await wait(tester, opened);
      expect(find.text('Reply sent'), findsOneWidget);
      expect(find.text(' Nice one! '), findsNothing);
      expect(find.text('Morning run'), findsOneWidget);
      // And on it goes.
      await wait(tester, shown);
      expect(find.text('Back home'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(NavigationDestination, 'Chats'));
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 4)); // "Reply sent" goes
      await tester.pumpAndSettle();
      expect(find.text('Nice one!'), findsOneWidget);
      await tester.tap(find.text('Nice one!'));
      await tester.pumpAndSettle();
      expect(find.text('Kasun Silva · Status'), findsOneWidget);
      expect(find.text('Morning run'), findsOneWidget);
    });

    testWidgets('a status reply that fails keeps its words, and is sent '
        'once', (tester) async {
      final server = FakeStatusServer(
        people: [
          FakeStatusServer.person('2', 'Kasun Silva', [
            FakeStatusServer.text('k1', 'Morning run', userId: '2'),
            FakeStatusServer.text('k2', 'Back home', userId: '2'),
          ]),
        ],
      );
      final chats = _FlakyChats()..failing = 2;
      await _pumpApp(
        tester,
        api: ApiClient(httpClient: server.client),
        chats: chats,
      );
      await _login(tester);
      await openTab(tester);
      await tester.tap(find.text('Kasun Silva'));
      await wait(tester, opened);
      await wait(tester, opened); // the page has slid in
      Future<void> send() async {
        await tester.tap(find.byTooltip('Send'));
        await wait(tester, opened);
        await wait(tester, opened); // what it said before has gone
      }

      await tester.enterText(find.byType(TextField), 'Nice one!');
      await tester.pump();
      await send();
      expect(find.text("Can't reach ChatWBee."), findsOneWidget);
      await wait(tester, shown * 2);
      expect(find.text('Morning run'), findsOneWidget);
      expect(find.text('Nice one!'), findsOneWidget);
      await send();
      // Other words are another message.
      await tester.enterText(find.byType(TextField), 'Nice!');
      await tester.pump();
      await send();
      expect(find.text('Reply sent'), findsOneWidget);
      expect(chats.tried, hasLength(3));
      expect(chats.tried[1].id, chats.tried[0].id);
      expect(chats.tried[2].id, isNot(chats.tried[0].id));
      expect(chats.tried.last.statusReply?.toJson(), {
        'statusId': 'k1',
        'ownerId': '2',
        'type': 'text',
        'text': 'Morning run',
      });

      // Written for one status, it isn't sent to the next.
      await tester.enterText(find.byType(TextField), 'For this one');
      await tester.pump();
      await tester.tapAt(const Offset(300, 300)); // the keyboard
      await tester.pump();
      await tester.tapAt(const Offset(300, 300)); // the next one
      await wait(tester, opened);
      expect(find.text('Back home'), findsOneWidget);
      expect(find.text('For this one'), findsNothing);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
    });

    testWidgets("the user's own status has nowhere to reply", (tester) async {
      await login(
        tester,
        FakeStatusServer(mine: [FakeStatusServer.text('m1', 'Hello there')]),
      );
      await openTab(tester);
      await tester.tap(find.text('My status'));
      await wait(tester, opened);
      expect(find.text('Hello there'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
    });

    testWidgets('a status goes as soon as its time is up, even on screen', (
      tester,
    ) async {
      final server = FakeStatusServer(people: []);
      await login(tester, server);
      server.people.add(
        FakeStatusServer.person('2', 'Kasun Silva', [
          FakeStatusServer.text(
            'k1',
            'Ending soon',
            userId: '2',
            left: const Duration(seconds: 3),
          ),
          FakeStatusServer.text(
            'k2',
            'Still here',
            userId: '2',
            left: const Duration(minutes: 2),
          ),
        ]),
      );
      await openTab(tester);
      await tester.tap(find.text('Kasun Silva'));
      await wait(tester, opened);
      expect(find.text('Ending soon'), findsOneWidget);
      await wait(tester, const Duration(seconds: 3));
      // Before its 5 seconds were up.
      expect(find.text('Still here'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Kasun Silva'), findsOneWidget);
      await wait(tester, const Duration(minutes: 2));
      expect(find.text('Kasun Silva'), findsNothing);
      expect(find.text('No updates yet'), findsOneWidget);
    });

    testWidgets('one the server no longer has is taken away', (tester) async {
      final server = FakeStatusServer(
        people: [
          FakeStatusServer.person('2', 'Kasun Silva', [
            FakeStatusServer.text('k1', 'Deleted meanwhile', userId: '2'),
            FakeStatusServer.text('k2', 'Still here', userId: '2'),
          ]),
        ],
      );
      await login(tester, server);
      await openTab(tester);
      server.gone.add('k1');
      await tester.tap(find.text('Kasun Silva'));
      await wait(tester, opened);
      // Seeing it answered 404: on to the next at once.
      expect(find.text('Still here'), findsOneWidget);
      await wait(tester, shown);
      await tester.pumpAndSettle();
      expect(find.text('VIEWED UPDATES'), findsOneWidget);
    });
  });

  group('realtime updates (Firestore)', () {
    testWidgets('once unlocked, who is typing and online comes live', (
      tester,
    ) async {
      final source = FakeRealtimeSource();
      // Firestore's changes reach the screen in the frame after.
      Future<void> settle([Duration after = Duration.zero]) async {
        await tester.pump(after);
        await tester.pump();
      }

      await _pumpApp(tester, api: _realtimeApi(), realtime: source);
      await _signIn(tester);
      // Not before the PIN: the server gives no token to a locked device.
      expect(source.tokens, isEmpty);
      await _enterCode(tester, FakeAuthRepository.oneTimePin);
      await _createPin(tester, '4821');
      expect(source.tokens, ['custom-token']);
      expect(source.signedInAs, '+94771234567');

      final kasunsTile = find.ancestor(
        of: find.text('Kasun Silva'),
        matching: find.byType(ChatTile),
      );
      final typingThere = find.descendant(
        of: kasunsTile,
        matching: find.text('typing…'),
      );
      source.setCollection('chats/c2/typing', [
        {'userId': '2', 'userName': 'Kasun Silva', 'updatedAt': clock.now()},
      ]);
      await settle();
      expect(typingThere, findsOneWidget);
      // Over unless it's updated again.
      await settle(Realtime.typingFresh + const Duration(seconds: 1));
      expect(typingThere, findsNothing);

      source.setDocument('users/2', {
        'name': 'Kasun Silva',
        'isOnline': true,
        'onlineOn': ['mobile'],
        'lastSeen': clock.now(),
      });
      await tester.tap(find.text('Kasun Silva').last);
      await tester.pumpAndSettle();
      expect(find.text('online'), findsOneWidget);
      expect(find.byIcon(Icons.smartphone_rounded), findsOneWidget);

      source.setCollection('chats/c2/typing', [
        {'userId': '2', 'userName': 'Kasun Silva', 'updatedAt': clock.now()},
      ]);
      await settle();
      expect(find.text('typing…'), findsOneWidget);
      expect(find.text('online'), findsNothing);
      expect(find.byIcon(Icons.smartphone_rounded), findsNothing);

      source.setDocument('users/2', {
        'name': 'Kasun Silva',
        'isOnline': false,
        'lastSeen': clock.now(),
      });
      await settle(Realtime.typingFresh + const Duration(seconds: 1));
      expect(find.textContaining('last seen today'), findsOneWidget);
    });

    testWidgets('hiding last seen and typing: nobody shows online or typing, '
        "not even from Firestore's documents", (tester) async {
      final source = FakeRealtimeSource();
      Future<void> settle([Duration after = Duration.zero]) async {
        await tester.pump(after);
        await tester.pump();
      }

      final api = ApiClient(
        httpClient: MockClient(
          (request) async => http.Response(
            jsonEncode({
              'success': true,
              if (request.url.path.endsWith('/auth/firebase-token'))
                'token': 'custom-token',
              if (request.url.path.endsWith('/users/me/privacy'))
                'privacy': {
                  'hideLastSeen': true,
                  'hideTyping': true,
                  'hideReadReceipts': false,
                },
            }),
            200,
          ),
        ),
      );
      await _pumpApp(tester, api: api, realtime: source);
      await _login(tester);
      expect(source.signedInAs, '+94771234567');

      source.setCollection('chats/c2/typing', [
        {'userId': '2', 'userName': 'Kasun Silva', 'updatedAt': clock.now()},
      ]);
      source.setDocument('users/2', {
        'name': 'Kasun Silva',
        'isOnline': true,
        'onlineOn': ['mobile'],
        'lastSeen': clock.now(),
      });
      await settle();
      final kasunsTile = find.ancestor(
        of: find.text('Kasun Silva'),
        matching: find.byType(ChatTile),
      );
      expect(kasunsTile, findsOneWidget);
      expect(
        find.descendant(of: kasunsTile, matching: find.text('typing…')),
        findsNothing,
      );

      await tester.tap(find.text('Kasun Silva').last);
      await tester.pumpAndSettle();
      expect(find.text('typing…'), findsNothing);
      expect(find.text('online'), findsNothing);
      expect(find.byIcon(Icons.smartphone_rounded), findsNothing);
      // Nothing instead, as WhatsApp shows.
      expect(find.textContaining('last seen'), findsNothing);
    });

    testWidgets("an admin's notices come and go in the app bar, also while "
        'a chat is open', (tester) async {
      var notices = <Map<String, Object?>>[];
      final source = FakeRealtimeSource();
      await _pumpApp(
        tester,
        realtime: source,
        api: ApiClient(
          httpClient: MockClient(
            (request) async => http.Response(
              jsonEncode({
                'success': true,
                if (request.url.path.endsWith('/auth/firebase-token'))
                  'token': 'custom-token',
                if (request.url.path.endsWith('/notices')) 'notices': notices,
              }),
              200,
            ),
          ),
        ),
      );
      await _login(tester);
      final icon = find.byTooltip('Scheduled maintenance');
      expect(_homeTitle, findsOneWidget);
      expect(icon, findsNothing);

      notices = [
        {
          'id': 3,
          'severity': 'warning',
          'title': 'Scheduled maintenance',
          'message': 'Back soon.',
        },
      ];
      source.setDocument('appLive/notices', {'version': 1});
      // It blinks, so it doesn't settle.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(icon, findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue);
      // Right beside the menu, on its left; only the icon until it's tapped.
      final title = tester.getRect(_homeTitle);
      final at = tester.getRect(icon);
      final menu = tester.getRect(find.byIcon(Icons.more_vert_rounded));
      expect(at.center.dy, moreOrLessEquals(menu.center.dy, epsilon: 1));
      expect(at.left, greaterThan(title.right));
      expect(at.right, lessThan(menu.left));
      expect(menu.left - at.right, lessThan(24));
      expect(find.text('Scheduled maintenance'), findsNothing);

      await tester.tap(icon);
      await tester.pumpAndSettle();
      expect(find.text('Scheduled maintenance'), findsOneWidget);
      expect(find.text('Back soon.'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Back soon.'), findsNothing);
      // Opened: it stays, still.
      expect(icon, findsOneWidget);

      // Switched off meanwhile: gone on the way back to the list.
      await tester.tap(find.text('Kasun Silva').last);
      await tester.pumpAndSettle();
      notices = [];
      source.setDocument('appLive/notices', {'version': 2});
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_homeTitle, findsOneWidget);
      expect(icon, findsNothing);
      // Lets the chat list reload.
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a call rings from Firestore, and once only when its push '
        'follows', (tester) async {
      final source = FakeRealtimeSource();
      final alerts = FakeCallAlerts();
      final push = FakePushService();
      await _pumpApp(
        tester,
        api: _realtimeApi(),
        realtime: source,
        alerts: alerts,
        push: push,
        calls: FakeCallsRepository(),
      );
      await _login(tester);

      final call = {
        'msg_type': '20',
        'action': 'call_incoming',
        'callId': 'call-9',
        'chatId': 'c2',
        'callType': 'audio',
        'isGroupCall': 'false',
        'callerId': '2',
        'callerName': 'Kasun Silva',
        'senderId': '2',
      };
      source.setDocument('callSignals/+94771234567', {
        ...call,
        'sentAt': clock.now().millisecondsSinceEpoch,
      });
      await tester.pump();
      expect(alerts.log, ['ring call-9']);

      push.arrive(call);
      await tester.pump();
      expect(alerts.log, ['ring call-9']);
      // Lets the chat list reload.
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('message notifications', () {
    const fromNimali = {
      'msg_type': '11',
      'action': 'new_message',
      'chatId': 'c1',
      'messageId': 'm6',
      'senderId': '1',
      'senderName': 'Nimali Perera',
    };

    testWidgets('a new message shows a notification, but not in its open '
        'chat', (tester) async {
      final push = FakePushService();
      final notifications = FakeMessageNotifications();
      await _pumpApp(tester, push: push, notifications: notifications);
      await _login(tester);

      push.arrive(fromNimali);
      await tester.pumpAndSettle();
      final notice = notifications.shown.single;
      expect(notice.chatId, 'c1');
      expect(notice.senderName, 'Nimali Perera');
      // Too big for the push: read from the server.
      expect(notice.text, 'Thanks 🙏');

      await tester.tap(find.text('Nimali Perera').last);
      await tester.pumpAndSettle();
      expect(notifications.cancelled, ['c1']);
      push.arrive({...fromNimali, 'messageId': 'm5'});
      await tester.pumpAndSettle();
      expect(notifications.shown, hasLength(1));

      // Sent from another of the user's own phones.
      push.arrive({
        ...fromNimali,
        'chatId': 'c2',
        'senderId': '+94771234567',
        'senderName': 'Demo User',
      });
      await tester.pumpAndSettle();
      expect(notifications.shown, hasLength(1));
      // Lets the chat list reload.
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('after a wrong PIN no notification tells of any chat', (
      tester,
    ) async {
      final push = FakePushService();
      final notifications = FakeMessageNotifications();
      final auth = FakeAuthRepository.signedIn(pin: '4821');
      await _pumpApp(
        tester,
        auth: auth,
        chats: _SlowServer(auth),
        push: push,
        notifications: notifications,
      );
      Future<void> arrive() async {
        push.arrive(fromNimali);
        push.arrive(
          {...fromNimali, 'action': 'group_announcement', 'chatId': 'c6'},
          title: 'Team Ballys',
          body: '📢 Closed on Friday',
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }

      await _enterCode(tester, '4821');
      await arrive();
      expect(notifications.shown, hasLength(1));
      expect(notifications.announced, hasLength(1));

      await _leaveAndComeBack(tester);
      await _enterCode(tester, '0000');
      expect(auth.emptyMode, isTrue);
      await arrive();
      expect(notifications.shown, hasLength(1));
      expect(notifications.announced, hasLength(1));
    });

    const fromChatWBee = {
      'msg_type': '11',
      'action': 'group_announcement',
      'chatId': 'c6',
    };

    testWidgets('an alert from ChatWBee shows once, in a muted chat too, but '
        'not in its open chat', (tester) async {
      final push = FakePushService();
      final notifications = FakeMessageNotifications();
      final chats = DummyChatRepository(DummyChatSource());
      await _pumpApp(
        tester,
        push: push,
        notifications: notifications,
        chats: chats,
      );
      await _login(tester);
      Future<void> announce() async {
        push.arrive(
          fromChatWBee,
          title: 'Team Ballys',
          body: '📢 Closed on Friday',
        );
        // The copy that refreshes the chat.
        push.arrive({...fromChatWBee, 'silent': 'true'});
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }

      await announce();
      expect(notifications.announced, [
        (chatId: 'c6', title: 'Team Ballys', body: '📢 Closed on Friday'),
      ]);
      expect(notifications.shown, isEmpty);

      await chats.mute('c6', MuteFor.always);
      await announce();
      expect(notifications.announced, hasLength(2));

      // Tapped: its chat opens, where the next one is read.
      notifications.onOpen!('c6');
      await tester.pumpAndSettle();
      expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).chatId, 'c6');
      expect(notifications.cancelled, ['c6']);
      await announce();
      expect(notifications.announced, hasLength(2));
    });

    testWidgets("ChatWBee's first message opens its chat before the list has "
        'it, with nothing to write in', (tester) async {
      final push = FakePushService();
      final chats = DummyChatRepository(DummyChatSource());
      await _pumpApp(tester, push: push, chats: chats);
      await _login(tester);
      chats.serve(
        const Chat(
          id: 'bee',
          user: User(id: 'bee', name: 'ChatWBee', photoAsset: chatWBeeLogo),
          isGroup: true,
          isSystem: true,
          adminOnlyMessaging: true,
        ),
        [
          Message(
            id: 'w',
            text: 'Welcome!',
            time: DateTime.now(),
            isMe: false,
            kind: MessageKind.system,
            systemEvent: 'welcome',
            cursor: 1,
            senderId: 'system',
          ),
        ],
      );

      push.tap({...fromChatWBee, 'action': 'group_welcome', 'chatId': 'bee'});
      // Open, while the list is on its way (300 ms).
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.text('Only ChatWBee can send messages here.'), findsNothing);
      expect(find.byType(MessageInput), findsNothing);
      expect(find.byTooltip('Voice call'), findsNothing);
      expect(find.text('End-to-end encrypted'), findsNothing);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Welcome!'), findsOneWidget);
      expect(find.text('Messages from the ChatWBee team'), findsOneWidget);
      expect(
        find.text('Only ChatWBee can send messages here.'),
        findsOneWidget,
      );
      expect(find.byType(MessageInput), findsNothing);
    });

    testWidgets('a tapped notification opens its chat, even one that '
        'started the app before the PIN', (tester) async {
      final push = FakePushService();
      final notifications = FakeMessageNotifications()..launchChat = 'c2';
      await _pumpApp(tester, push: push, notifications: notifications);
      await _login(tester);
      String openChat() =>
          tester.widget<ChatScreen>(find.byType(ChatScreen)).chatId;
      expect(openChat(), 'c2');

      // Another chat's, while one is open.
      notifications.onOpen!('c1');
      await tester.pumpAndSettle();
      expect(openChat(), 'c1');

      // iOS: the push's own alert.
      push.tap({...fromNimali, 'chatId': 'c2'});
      await tester.pumpAndSettle();
      expect(openChat(), 'c2');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
    });

    testWidgets('signed out by another device, the phone forgets its keys '
        'and asks to sign in', (tester) async {
      final push = FakePushService();
      final e2ee = FakeE2eeRepository();
      await _pumpApp(tester, push: push, e2ee: e2ee);
      await _login(tester);

      push.arrive({'msg_type': '11', 'action': 'device_signed_out'});
      await tester.pumpAndSettle();
      expect(e2ee.wiped, isTrue);
      // The keyring kept for logging in again goes too.
      expect(e2ee.forgotKeptKeyrings, isNotNull);
      expect(e2ee.forgotKeptKeyrings, isNot('all'));
      expect(find.text('Send code'), findsOneWidget);
    });
  });

  testWidgets('a group with a call on offers to join it', (tester) async {
    final chats = DummyChatRepository(DummyChatSource());
    final calls = FakeCallsRepository()
      ..running = const CallInfo(
        callId: 'g-call',
        chatId: 'c6',
        isGroup: true,
        status: 'ongoing',
        callerName: 'Kasun Silva',
      );
    await _pumpApp(
      tester,
      chats: chats,
      groups: _FakeGroups(chats),
      calls: calls,
    );
    await _login(tester);
    await tester.tap(find.text('Team Ballys'));
    await tester.pumpAndSettle();
    expect(find.text('A voice call is on'), findsOneWidget);
    expect(find.text('Started by Kasun Silva'), findsOneWidget);

    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(calls.log, ['join g-call']);
    expect(find.byType(CallScreen), findsOneWidget);
    await tester.tap(find.byIcon(Icons.call_end_rounded));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('search empty state can clear the query', (tester) async {
    await _pumpApp(tester);
    await _login(tester);

    final searchField = find.byType(TextField).first;
    await tester.enterText(searchField, 'no matching chat');
    await tester.pumpAndSettle();
    expect(find.text('No chats found'), findsOneWidget);

    await tester.tap(find.text('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('No chats found'), findsNothing);
    expect(find.text('Kasun Silva'), findsOneWidget);
    expect(tester.widget<TextField>(searchField).controller?.text, isEmpty);
  });

  testWidgets('Settings is last in the menu, not in the bottom bar', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _login(tester);
    expect(
      tester
          .widgetList<NavigationDestination>(find.byType(NavigationDestination))
          .map((tab) => tab.label),
      ['Chats', 'Status', 'Contacts', 'Calls'],
    );
    expect(find.text('Settings'), findsNothing);

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Settings')).dy,
      greaterThan(tester.getTopLeft(find.text('Starred messages')).dy),
    );
    // Logging out is in Settings.
    expect(find.text('Logout'), findsNothing);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsNothing);
    expect(_homeTitle, findsOneWidget);
  });

  testWidgets('settings can switch dark mode and follow device theme', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _login(tester);

    MaterialApp app() => tester.widget<MaterialApp>(find.byType(MaterialApp));
    await _openSettings(tester);
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('App theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(app().themeMode, ThemeMode.dark);

    await tester.tap(find.widgetWithText(InkWell, 'Ocean Blue'));
    await tester.pumpAndSettle();
    expect(app().theme!.colorScheme.primary, AppThemePalette.ocean.primary);

    await tester.scrollUntilVisible(
      find.byType(Slider),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ThemeScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.drag(find.byType(Slider), const Offset(120, 0));
    await tester.pumpAndSettle();
    final selectedFontSize = tester.widget<Slider>(find.byType(Slider)).value;
    expect(selectedFontSize, greaterThan(15));
    expect(find.text('${selectedFontSize.round()} px'), findsOneWidget);

    await tester.ensureVisible(find.text('App theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('App theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('System default').last);
    await tester.pumpAndSettle();
    expect(app().themeMode, ThemeMode.system);
  });

  testWidgets("a chat theme is shown first, then set: the chats' colour and "
      'wallpaper change, not the app\'s', (tester) async {
    await _pumpApp(tester);
    await _login(tester);
    final container = ProviderScope.containerOf(tester.element(_homeTitle));
    await _openSettings(tester);
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Default chat theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default chat theme'));
    await tester.pumpAndSettle();

    // Only looked at: nothing changes.
    await tester.tap(find.text('Rose'));
    await tester.pumpAndSettle();
    expect(find.textContaining('the ones you send'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(container.read(chatColorProvider), isNull);

    await tester.tap(find.text('Rose'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set for all chats'));
    await tester.pumpAndSettle();
    expect(container.read(chatWallpaperProvider), ChatWallpaper.rose);
    const rose = Color(0xFFB54B74);
    expect(container.read(chatColorProvider), rose);

    // The colour alone, with the wallpaper kept.
    await tester.ensureVisible(find.text('Chat colour'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chat colour'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Colour 4'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set for all chats'));
    await tester.pumpAndSettle();
    const blue = Color(0xFF2169B2);
    expect(container.read(chatColorProvider), blue);
    expect(container.read(chatWallpaperProvider), ChatWallpaper.rose);

    // And the wallpaper alone.
    await tester.tap(find.text('Wallpaper'));
    await tester.pumpAndSettle();
    expect(find.text('Choose from gallery'), findsOneWidget);
    await tester.tap(find.text('Night'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set for all chats'));
    await tester.pumpAndSettle();
    expect(container.read(chatWallpaperProvider), ChatWallpaper.night);
    expect(container.read(chatColorProvider), blue);

    for (var i = 0; i < 3; i++) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Nimali Perera').last);
    await tester.pumpAndSettle();
    Color primary(Finder finder) =>
        Theme.of(tester.element(finder.first)).colorScheme.primary;
    expect(primary(find.byType(MessageBubble)), blue);
    expect(primary(find.byType(ChatScreen)), AppThemePalette.green.primary);
  });

  group('view once (MOBILE_INTEGRATION §8)', () {
    const sunil = User(id: '+94770000009', name: 'Sunil');
    // A 1×1 PNG.
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9Q'
      'DwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    Message card(
      String id,
      int cursor, {
      AttachmentKind? kind,
      bool isMe = false,
      bool opened = false,
    }) {
      final what = ViewOnce(kind: kind, opened: opened, senderDevice: 1);
      return Message(
        id: id,
        text: what.preview,
        time: DateTime.now().subtract(Duration(minutes: 100 - cursor)),
        isMe: isMe,
        senderId: isMe ? 'me' : sunil.id,
        senderName: sunil.name,
        cursor: cursor,
        status: MessageStatus.delivered,
        kind: MessageKind.viewOnce,
        viewOnce: what,
      );
    }

    Finder tile() =>
        find.ancestor(of: find.text('Sunil'), matching: find.byType(ChatTile));
    Finder inTile(Finder what) => find.descendant(of: tile(), matching: what);
    final photo = find.byKey(const ValueKey('view-once-photo'));

    testWidgets("someone's view once photo is a card, opens full screen "
        "once, and then it's 'Opened'", (tester) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'k', user: sunil), [
          card('v', 10, kind: AttachmentKind.image),
        ]);
      chats.viewOnceContents['v'] = ViewOnceContent(
        text: 'Just for *you*',
        attachment: const MessageAttachment(kind: AttachmentKind.image),
        bytes: png,
      );
      final screen = _FakeScreenSecurity();
      await _pumpApp(
        tester,
        chats: chats,
        overrides: [screenSecurityProvider.overrideWithValue(screen)],
      );
      await _login(tester);

      // The list: the mark and what it is.
      expect(
        inTile(find.byKey(const ValueKey('view-once-mark'))),
        findsOneWidget,
      );
      expect(inTile(find.textContaining('Photo')), findsOneWidget);
      await tester.tap(tile());
      await tester.pumpAndSettle();

      final bubble = find.byKey(const ValueKey('view-once-v'));
      Finder inBubble(String text) =>
          find.descendant(of: bubble, matching: find.text(text));
      // What a screen reader says for it.
      Finder labelled(String label) => find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == label,
      );
      // One line, as on WhatsApp: the mark, what it is, the time.
      expect(inBubble('Photo'), findsOneWidget);
      expect(
        find.descendant(
          of: bubble,
          matching: find.byKey(const ValueKey('view-once-mark')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bubble, matching: labelled('View once photo')),
        findsOneWidget,
      );
      expect(photo, findsNothing);
      expect(find.textContaining('Just for'), findsNothing);

      await tester.tap(bubble);
      await tester.pump();
      expect(
        find.descendant(
          of: bubble,
          matching: find.byKey(const ValueKey('view-once-opening')),
        ),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(photo, findsOneWidget);
      expect(find.text('Just for you'), findsOneWidget); // its caption
      expect(find.text('View once photo'), findsOneWidget);
      expect(screen.secured, [true]);
      // Nothing to keep it with.
      expect(find.byTooltip('Save'), findsNothing);
      expect(find.byTooltip('Forward'), findsNothing);

      // Hidden while the screen is recorded (iPhone).
      screen.recording.add(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('view-once-hidden')), findsOneWidget);
      expect(photo, findsNothing);
      screen.recording.add(false);
      await tester.pumpAndSettle();
      expect(photo, findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(screen.secured, [true, false]);
      expect(chats.viewOnceOpened, ['v']);
      expect(inBubble('Opened'), findsOneWidget);
      expect(inBubble('Photo'), findsNothing);
      expect(
        find.descendant(
          of: bubble,
          matching: labelled('View once photo, opened'),
        ),
        findsOneWidget,
      );

      // Only once: an opened one doesn't even ask.
      await tester.tap(bubble);
      await tester.pump();
      expect(
        find.descendant(
          of: bubble,
          matching: find.byKey(const ValueKey('view-once-opening')),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(photo, findsNothing);
      expect(find.text('You already opened this.'), findsNothing);
      expect(chats.viewOnceOpened, ['v']);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inTile(find.textContaining('Opened')), findsOneWidget);
    });

    testWidgets('one already opened on another device says so, and can no '
        'longer be opened', (tester) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'k', user: sunil), [card('v', 10)]);
      final screen = _FakeScreenSecurity();
      await _pumpApp(
        tester,
        chats: chats,
        overrides: [screenSecurityProvider.overrideWithValue(screen)],
      );
      await _login(tester);
      await tester.tap(tile());
      await tester.pumpAndSettle();
      final bubble = find.byKey(const ValueKey('view-once-v'));
      expect(
        find.descendant(of: bubble, matching: find.text('Message')),
        findsOneWidget,
      );

      // Opened on the user's other phone meanwhile.
      chats.viewOnceContents['v'] = const ViewOnceContent(text: 'Hi');
      chats.markViewOnceOpened('k', 'v');
      await tester.tap(bubble);
      await tester.pumpAndSettle();
      expect(find.text('You already opened this.'), findsOneWidget);
      expect(
        find.descendant(of: bubble, matching: find.text('Opened')),
        findsOneWidget,
      );
      expect(screen.secured, isEmpty);
    });

    testWidgets("the user's own: sent, then gone from the phone; it can be "
        "replied to, but not copied, forwarded or edited", (tester) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'k', user: sunil), [
          Message(
            id: 'hi',
            text: 'Hi',
            time: DateTime.now().subtract(const Duration(minutes: 5)),
            isMe: false,
            senderId: sunil.id,
            cursor: 1,
          ),
        ]);
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(tile());
      await tester.pumpAndSettle();

      final conversation = ProviderScope.containerOf(
        tester.element(find.byType(MessageBubble).first),
      ).read(conversationProvider('k').notifier);
      unawaited(
        conversation.sendAttachment(
          messageId: 'p1',
          attachment: const MessageAttachment(
            kind: AttachmentKind.image,
            fileName: 'beach.jpg',
            localPath: '/kept/p1/beach.jpg',
          ),
          caption: 'Our secret beach',
          viewOnce: true,
        ),
      );
      await tester.pump();
      final bubble = find.byKey(const ValueKey('view-once-p1'));
      Finder inBubble(String text) =>
          find.descendant(of: bubble, matching: find.text(text));
      // Even while it's sent: a card, never the photo or the caption.
      expect(inBubble('Photo'), findsOneWidget);
      expect(find.textContaining('secret beach'), findsNothing);
      expect(find.byType(AttachmentView), findsNothing);
      await tester.pump(const Duration(milliseconds: 400)); // sent
      await tester.pumpAndSettle();

      final sent = chats.serverMessages('k').last;
      expect(sent.kind, MessageKind.viewOnce);
      expect(sent.attachment, isNull);
      expect(sent.text, '📷 View once photo');
      expect(inBubble('Photo'), findsOneWidget);
      expect(find.textContaining('secret beach'), findsNothing);
      // The sender can't open it.
      await tester.tap(bubble);
      await tester.pumpAndSettle();
      expect(photo, findsNothing);

      await tester.longPress(bubble);
      await tester.pumpAndSettle();
      for (final action in ['Reply', 'Info', 'Delete']) {
        expect(find.text(action), findsOneWidget, reason: action);
      }
      for (final action in ['Copy', 'Forward', 'Edit']) {
        expect(find.text(action), findsNothing, reason: action);
      }
      await tester.tap(find.text('Reply'));
      await tester.pumpAndSettle();
      expect(find.text('📷 View once photo'), findsOneWidget); // the quote

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inTile(find.textContaining('Photo')), findsOneWidget);
      expect(inTile(find.textContaining('secret')), findsNothing);
    });

    testWidgets('a text the user sends view once is a card from the start, '
        'and its words are gone once sent', (tester) async {
      final chats = DummyChatRepository(DummyChatSource())
        ..serve(const Chat(id: 'k', user: sunil), [
          Message(
            id: 'hi',
            text: 'Hi',
            time: DateTime.now().subtract(const Duration(minutes: 5)),
            isMe: false,
            senderId: sunil.id,
            cursor: 1,
          ),
        ]);
      await _pumpApp(tester, chats: chats);
      await _login(tester);
      await tester.tap(tile());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'The code is 4321');
      await tester.pump(); // the mic turns into send
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('view-once-toggle')));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pump();
      // Even while it's sent: a card.
      final card = find.byType(ViewOnceCard);
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('Message')),
        findsOneWidget,
      );
      expect(find.textContaining('4321'), findsNothing);
      await tester.pump(const Duration(milliseconds: 400)); // sent
      await tester.pumpAndSettle();

      final sent = chats.serverMessages('k').last;
      expect(sent.kind, MessageKind.viewOnce);
      expect(sent.type, 'text');
      expect(sent.text, 'View once message');
      expect(find.textContaining('4321'), findsNothing);
      expect(
        find.descendant(of: card, matching: find.text('Message')),
        findsOneWidget,
      );
      final given = chats.given.last;
      expect(given.text, 'The code is 4321');
      expect(given.viewOnce, const ViewOnce());
      // The switch is off again.
      await tester.enterText(find.byType(TextField), 'Got it?');
      await tester.pump();
      expect(find.byTooltip('View once'), findsOneWidget);

      // A link in it goes without its preview.
      final conversation = ProviderScope.containerOf(
        tester.element(find.byType(MessageBubble).first),
      ).read(conversationProvider('k').notifier);
      unawaited(
        conversation.send(
          'Menu https://ballys.lk/menu',
          link: MessageLink(url: 'https://ballys.lk/menu', title: 'Menu'),
          viewOnce: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(chats.given.last.text, 'Menu https://ballys.lk/menu');
      expect(chats.given.last.link, isNull);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inTile(find.textContaining('Message')), findsOneWidget);
      expect(inTile(find.textContaining('4321')), findsNothing);
    });
  });

  test('custom wallpaper stores image data for chat backgrounds', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final bytes = Uint8List.fromList([1, 2, 3]);

    container
        .read(chatWallpaperProvider.notifier)
        .setWallpaper(ChatWallpaper.customImage(bytes));

    final wallpaper = container.read(chatWallpaperProvider);

    expect(wallpaper.id, 'custom');
    expect(wallpaper.imageBytes, same(bytes));
    final decoration = wallpaper.decorationFor(Brightness.light);
    expect(decoration.image, isNotNull);
    expect(decoration.gradient, isNull);
  });
}
