import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/auth/providers/auth_provider.dart';
import 'package:chat_app/features/profile/view/profile_screen.dart';
import 'package:chat_app/features/settings/view/settings_screen.dart';
import 'package:chat_app/shared/widgets/avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubAuthNotifier extends AuthNotifier {
  _StubAuthNotifier(this._account);

  final Account _account;

  @override
  Future<Account?> build() async => _account;
}

Future<void> _pumpSettings(WidgetTester tester, User user) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authProvider.overrideWith(
          () => _StubAuthNotifier(
            Account(
              user: user,
              status: AccountStatus.approved,
              device: const DeviceStatus(
                signalDeviceId: 1,
                role: DeviceRole.primary,
                pinStatus: PinStatus.unlocked,
              ),
            ),
          ),
        ),
        appVersionProvider.overrideWith((_) async => '1.0.0 (1)'),
      ],
      child: const MaterialApp(home: SettingsScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets("the user's about, photo, name and number are on top, and the "
      'pencil edits them', (tester) async {
    await _pumpSettings(
      tester,
      const User(id: '+94771234567', name: 'Tharindu', about: 'At work'),
    );
    double y(Finder finder) => tester.getCenter(finder).dy;
    final photo = find.byType(Avatar);
    expect(y(find.text('At work')), lessThan(y(photo)));
    expect(y(photo), lessThan(y(find.text('Tharindu'))));
    expect(y(find.text('Tharindu')), lessThan(y(find.text('+94771234567'))));
    expect(
      y(find.text('+94771234567')),
      lessThan(y(find.text('Linked devices'))),
    );

    await tester.tap(find.byTooltip('Edit profile'));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('At work'));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);
  });

  testWidgets('without a name the number shows once; large text and a long '
      'about fit a small phone', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await _pumpSettings(
      tester,
      User(id: '+94771234567', name: '+94771234567', about: 'Busy ' * 25),
    );
    expect(find.text('+94771234567'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
