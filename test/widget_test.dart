import 'dart:typed_data';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/theme/app_theme.dart';
import 'package:chat_app/core/theme/theme_mode_provider.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/auth_repository.dart';
import 'package:chat_app/main.dart';
import 'package:chat_app/shared/widgets/app_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for Firebase Phone Auth and the ChatWBee API.
class FakeAuthRepository implements AuthRepository {
  static const validCode = '123456';

  FakeAuthRepository({this.status = AccountStatus.approved});

  /// A phone that already signed in and chose [pin], as on app start.
  FakeAuthRepository.signedIn({required String this.pin})
    : status = AccountStatus.approved,
      _account = const Account(
        user: User(id: '+94771234567', name: 'Demo User', isOnline: true),
        status: AccountStatus.approved,
      );

  /// The status the server reports on the next sign-in or refresh.
  AccountStatus status;
  Account? _account;
  String? codeSentTo;
  SignUpDetails? signUp;
  String? pin;
  int pinFailures = 0;

  bool get isSignedIn => _account != null;

  @override
  Future<bool> hasPin() async => pin != null;

  @override
  Future<void> setPin(String pin) async {
    this.pin = pin;
    pinFailures = 0;
  }

  @override
  Future<PinCheck> checkPin(String pin) async {
    if (pin == this.pin) {
      pinFailures = 0;
      return const PinCheck.correct();
    }
    pinFailures++;
    return PinCheck.wrong(5 - pinFailures);
  }

  @override
  Stream<ApiException> get authErrors => const Stream.empty();

  @override
  Future<Account?> restoreSession() async => _account;

  @override
  Future<Account> refreshAccount() async =>
      _account = Account(user: _account!.user, status: status);

  @override
  Future<void> sendCode(
    String phoneNumber, {
    int? resendToken,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(PhoneCredential credential) onVerified,
    required void Function(AuthException error) onFailed,
  }) async {
    codeSentTo = phoneNumber;
    onCodeSent('verification-id', 1);
  }

  @override
  PhoneCredential credentialFromCode(String verificationId, String smsCode) =>
      PhoneCredential(smsCode);

  @override
  Future<Account> signIn(
    PhoneCredential credential, {
    SignUpDetails? signUp,
  }) async {
    if (credential.raw != validCode) {
      throw const AuthException('That code is incorrect. Please try again.');
    }
    this.signUp = signUp;
    return _account = Account(
      user: User(
        id: codeSentTo!,
        name: signUp?.name ?? 'Demo User',
        isOnline: true,
      ),
      status: status,
    );
  }

  @override
  Future<void> signOut() => clearLocalSession();

  @override
  Future<void> clearLocalSession() async {
    _account = null;
    pin = null;
  }
}

Future<FakeAuthRepository> _pumpApp(
  WidgetTester tester, {
  FakeAuthRepository? auth,
}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repository = auth ?? FakeAuthRepository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authRepositoryProvider.overrideWithValue(repository)],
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
  expect(find.text('Create a PIN'), findsOneWidget);
  await _enterCode(tester, pin);
  expect(find.text('Confirm your PIN'), findsOneWidget);
  await _enterCode(tester, pin);
}

/// Verifies the number by SMS, then chooses a PIN.
Future<void> _login(WidgetTester tester) async {
  await _sendCodeTo(tester, '771234567');
  await _enterCode(tester, FakeAuthRepository.validCode);
  await _createPin(tester, '1234');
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
    expect(find.text('Messages'), findsNothing);

    await _enterCode(tester, FakeAuthRepository.validCode);
    expect(find.text('Enter the code'), findsNothing);
    expect(auth.signUp, isNull);

    await _createPin(tester, '4321');
    expect(auth.pin, '4321');
    expect(find.text('Messages'), findsOneWidget);
  });

  testWidgets('creating a PIN asks for it twice', (tester) async {
    final auth = await _pumpApp(tester);
    await _sendCodeTo(tester, '771234567');
    await _enterCode(tester, FakeAuthRepository.validCode);

    await _enterCode(tester, '1111');
    await _enterCode(tester, '2222');
    expect(find.text('PINs do not match. Please try again.'), findsOneWidget);
    expect(find.text('Create a PIN'), findsOneWidget);
    expect(auth.pin, isNull);

    await _createPin(tester, '1111');
    expect(auth.pin, '1111');
    expect(find.text('Messages'), findsOneWidget);
  });

  testWidgets('opening the app again logs in with the PIN', (tester) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository.signedIn(pin: '1234'),
    );
    expect(find.text('Welcome back 👋'), findsOneWidget);
    expect(find.text('Enter your 4-digit PIN to log in'), findsOneWidget);
    expect(find.text('Demo User · +94771234567'), findsOneWidget);
    expect(find.text('Mobile number'), findsNothing);

    await _enterCode(tester, '0000');
    expect(find.text('Incorrect PIN. 4 tries left.'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      isEmpty,
    );
    expect(find.text('Messages'), findsNothing);

    await _enterCode(tester, '1234');
    expect(find.text('Messages'), findsOneWidget);
    expect(auth.pinFailures, 0);
  });

  testWidgets('too many wrong PINs need the SMS code again', (tester) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository.signedIn(pin: '1234'),
    );
    for (var i = 0; i < 5; i++) {
      await _enterCode(tester, '0000');
    }
    expect(auth.isSignedIn, isFalse);
    expect(
      find.text('Too many wrong PINs. Log in with your mobile number again.'),
      findsOneWidget,
    );
    expect(find.text('Mobile number'), findsNWidgets(2));
  });

  testWidgets('forgot PIN goes back to the SMS login', (tester) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository.signedIn(pin: '1234'),
    );
    await tester.tap(find.text('Forgot PIN?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(auth.isSignedIn, isFalse);
    expect(find.text('Mobile number'), findsNWidgets(2));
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

  testWidgets('signup asks for a selfie, name and mobile number only', (
    tester,
  ) async {
    final auth = await _pumpApp(tester);
    await tester.tap(find.text('Sign up'));
    await tester.pumpAndSettle();

    expect(find.text('Join ChatWBee'), findsOneWidget);
    expect(find.byType(AppLogo), findsNothing);
    expect(find.text('Start face verification'), findsOneWidget);
    expect(find.text('Full name'), findsOneWidget);
    expect(find.text('Mobile number'), findsNWidgets(2));
    expect(find.text('Membership number'), findsNothing);
    expect(find.text('PIN'), findsNothing);

    await tester.ensureVisible(find.text('Send code'));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter your name'), findsOneWidget);
    expect(find.text('Please enter your mobile number'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'Member Test');
    await tester.enterText(find.byType(TextFormField).at(1), '771234567');
    await tester.ensureVisible(find.text('Send code'));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Please take a selfie to continue.'), findsOneWidget);
    expect(auth.codeSentTo, isNull);
  });

  testWidgets('a pending account waits for approval', (tester) async {
    final auth = await _pumpApp(
      tester,
      auth: FakeAuthRepository(status: AccountStatus.pending),
    );
    await _login(tester);
    expect(find.text('Waiting for approval'), findsOneWidget);
    expect(find.text('+94771234567'), findsOneWidget);
    expect(find.text('Messages'), findsNothing);

    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for approval'), findsOneWidget);

    auth.status = AccountStatus.approved;
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Messages'), findsOneWidget);
  });

  testWidgets('a pending account can log out', (tester) async {
    await _pumpApp(
      tester,
      auth: FakeAuthRepository(status: AccountStatus.pending),
    );
    await _login(tester);
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back 👋'), findsOneWidget);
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
  });

  testWidgets('login, chat, send, logout', (tester) async {
    await _pumpApp(tester);
    await _login(tester);
    expect(find.text('Messages'), findsOneWidget);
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

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Demo User'), findsOneWidget);
    await tester.tap(find.text('Logout'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back 👋'), findsOneWidget);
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

  testWidgets('settings can switch dark mode and follow device theme', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _login(tester);

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    expect(find.text('Chat Theme'), findsOneWidget);
    expect(find.text('Dark mode'), findsOneWidget);
    expect(find.text('Use device theme'), findsOneWidget);
    await tester.ensureVisible(find.text('Chat wallpaper'));
    await tester.drag(find.byType(ListView).at(1), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('Gallery'), findsOneWidget);
    expect(find.byIcon(Icons.add_photo_alternate_outlined), findsOneWidget);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );

    await tester.tap(find.text('Ocean Blue'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MaterialApp>(find.byType(MaterialApp))
          .theme!
          .colorScheme
          .primary,
      AppThemePalette.ocean.primary,
    );

    await tester.tap(find.text('Ocean'));
    await tester.pumpAndSettle();
    expect(find.text('Ocean'), findsNWidgets(2));

    await tester.ensureVisible(find.text('Font size'));
    await tester.drag(find.byType(Slider), const Offset(120, 0));
    await tester.pumpAndSettle();
    final selectedFontSize = tester.widget<Slider>(find.byType(Slider)).value;
    expect(selectedFontSize, greaterThan(15));
    expect(find.text('${selectedFontSize.round()} px'), findsOneWidget);

    await tester.tap(find.text('Use device theme'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );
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
    expect(wallpaper.decoration.image, isNotNull);
    expect(wallpaper.decoration.gradient, isNull);
  });
}
