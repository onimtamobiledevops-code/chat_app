import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/theme/app_theme.dart';
import 'package:chat_app/core/utils/format.dart';
import 'package:chat_app/data/models/notice_models.dart';
import 'package:chat_app/features/links/link_previews.dart';
import 'package:chat_app/features/notices/notice_button.dart';
import 'package:chat_app/features/realtime/realtime.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_realtime.dart';

Map<String, Object?> _notice({
  int id = 3,
  String severity = 'warning',
  String title = 'Scheduled maintenance',
  String message = 'Back soon.',
  Object? startsAt,
  Object? endsAt,
  Object? linkUrl,
  Object? linkLabel,
}) => {
  'id': id,
  'type': 'maintenance_scheduled',
  'severity': severity,
  'title': title,
  'message': message,
  'audience': 'all',
  'startsAt': startsAt,
  'endsAt': endsAt,
  'linkUrl': linkUrl,
  'linkLabel': linkLabel,
  'updatedAt': '2026-12-14T17:00:00+05:30',
};

/// `GET /notices`, answering with [notices].
class _Server {
  List<Map<String, Object?>> notices = [];
  final asked = <http.Request>[];

  /// Answered instead, e.g. by a Wi-Fi sign-in page.
  http.Response? instead;

  /// The next answers wait for these, in order.
  final slow = <Completer<void>>[];

  late final api = ApiClient(
    httpClient: MockClient((request) async {
      asked.add(request);
      final response =
          instead ??
          http.Response(
            jsonEncode({'success': true, 'notices': notices}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
      if (slow.isNotEmpty) await slow.removeAt(0).future;
      return response;
    }),
  )..token = 'session';
}

void main() {
  group('a notice', () {
    AppNotice? read(Map<String, Object?> json) => AppNotice.fromJson(json);

    test('has its times filled in, in this time zone', () {
      const start = '2026-12-19T22:00:00+05:30';
      const end = '2026-12-19T23:30:00+05:30';
      String local(String time) =>
          formatDateTime(DateTime.parse(time).toLocal());
      final notice = read(
        _notice(
          message: 'Away from {start} to {end}. Back at {end}!',
          startsAt: start,
          endsAt: end,
        ),
      )!;
      expect(
        notice.message.replaceAll('\u00A0', ' '),
        'Away from ${local(start)} to ${local(end)}. Back at ${local(end)}!',
      );
      expect(
        formatDateTime(DateTime(2026, 12, 19, 22)),
        'Sat 19 Dec, 10:00 PM',
      );
      expect(formatDateTime(DateTime(2027, 1, 1, 0, 5)), 'Fri 1 Jan, 12:05 AM');
    });

    test('never shows {start} or {end} as they are', () {
      final message = read(_notice(message: 'From {start} to {end}'))!.message;
      expect(message, isNot(contains('{')));
    });

    test('is blue when the severity is unknown', () {
      expect(read(_notice(severity: 'critical'))!.severity.name, 'critical');
      expect(read(_notice(severity: 'new'))!.severity, NoticeSeverity.info);
    });

    test('links to web pages only', () {
      Uri? link(Object? url) => read(_notice(linkUrl: url))!.link;
      expect(link('https://bcqr.lk/app'), Uri.parse('https://bcqr.lk/app'));
      expect(link('HTTP://bcqr.lk'), isNotNull);
      for (final url in [
        null,
        '',
        '/app',
        'javascript:alert(1)',
        'tel:+94771234567',
        'intent://scan/#Intent;end',
        'file:///etc/hosts',
        'https://',
        7,
      ]) {
        expect(link(url), isNull, reason: '$url');
      }
    });

    test('is left out when there is nothing to show', () {
      expect(
        AppNotice.listFrom({
          'notices': [
            _notice(id: 2, title: ' ', message: ''),
            'nonsense',
            {'title': 'No id'},
            _notice(id: 1),
          ],
        }).map((notice) => notice.id),
        [1],
      );
      expect(AppNotice.listFrom({}), isEmpty);
    });
  });

  group('the notice icon', () {
    late _Server server;
    late FakeRealtimeSource firestore;
    late List<Uri> opened;

    /// Whether the phone can open links.
    late bool opens;
    setUp(() {
      server = _Server();
      firestore = FakeRealtimeSource(signedInAs: 'me');
      opened = [];
      opens = true;
    });

    final button = find.byType(IconButton);
    final sheet = find.byType(BottomSheet);

    /// With [still], as with animations switched off: it doesn't blink, so
    /// it settles.
    Future<void> pump(
      WidgetTester tester, {
      bool realtime = true,
      ThemeData? theme,
      bool still = true,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiClientProvider.overrideWithValue(server.api),
            realtimeProvider.overrideWith(
              (ref) async => realtime
                  ? Realtime(firestore, phone: 'me', token: () async => null)
                  : null,
            ),
            linkOpenerProvider.overrideWithValue((url) async {
              if (opens) opened.add(url);
              return opens;
            }),
          ],
          child: MaterialApp(
            theme: theme ?? AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: still),
              child: child!,
            ),
            home: const Scaffold(body: Center(child: NoticeButton())),
          ),
        ),
      );
      if (still) {
        await tester.pumpAndSettle();
      } else {
        await tester.pump();
        await tester.pump();
      }
    }

    Future<void> open(WidgetTester tester) async {
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    Future<void> close(WidgetTester tester) async {
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
    }

    testWidgets('are asked for without signing in, for this platform', (
      tester,
    ) async {
      server.notices = [_notice()];
      await pump(tester);
      // Only the icon, until it's tapped.
      expect(find.byTooltip('Scheduled maintenance'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.text('Scheduled maintenance'), findsNothing);
      await open(tester);
      expect(find.text('Scheduled maintenance'), findsOneWidget);
      expect(find.text('Back soon.'), findsOneWidget);
      // No link: only a button that closes this, leaving the notice.
      expect(
        find.descendant(
          of: sheet,
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(find.byTooltip('Scheduled maintenance'), findsOneWidget);
      final request = server.asked.single;
      expect(request.url.path, endsWith('/api/notices'));
      expect(request.url.queryParameters, {'platform': 'android'});
      expect(request.headers, isNot(contains('Authorization')));
    });

    testWidgets(
      'say ios on an iPhone',
      (tester) async {
        await pump(tester);
        expect(server.asked.single.url.queryParameters, {'platform': 'ios'});
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('come and go as an admin switches them', (tester) async {
      await pump(tester);
      expect(button, findsNothing);
      // Firestore's first value isn't a change.
      expect(server.asked, hasLength(1));

      server.notices = [
        _notice(id: 4, title: 'Newer', severity: 'critical'),
        _notice(),
      ];
      firestore.setDocument('appLive/notices', {'version': 1});
      await tester.pumpAndSettle();
      expect(server.asked, hasLength(2));
      expect(find.byTooltip('2 notices'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      await open(tester);
      expect(find.text('2 notices'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Newer')).dy,
        lessThan(tester.getTopLeft(find.text('Scheduled maintenance')).dy),
      );

      // Changed while they're open.
      server.notices = [_notice(message: 'Later than planned.')];
      firestore.setDocument('appLive/notices', {'version': 2});
      await tester.pumpAndSettle();
      expect(find.text('Newer'), findsNothing);
      expect(find.text('Later than planned.'), findsOneWidget);
      expect(find.byTooltip('Scheduled maintenance'), findsOneWidget);

      // The last one switched off: they close, and the icon goes.
      server.notices = [];
      firestore.setDocument('appLive/notices', {'version': 3});
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(button, findsNothing);
    });

    testWidgets("show the most serious one's icon, the newest among equals", (
      tester,
    ) async {
      IconData? shown() => tester
          .widget<Icon>(
            find.descendant(of: button, matching: find.byType(Icon)),
          )
          .icon;
      server.notices = [
        _notice(id: 1, severity: 'success'),
        _notice(id: 2, severity: 'info', title: 'Newer'),
        _notice(id: 3, severity: 'info'),
      ];
      await pump(tester);
      expect(shown(), Icons.info_outline_rounded);
      expect(find.byTooltip('3 notices'), findsOneWidget);

      server.notices = [
        _notice(id: 1, severity: 'info'),
        _notice(id: 2, severity: 'critical'),
        _notice(id: 3, severity: 'warning'),
      ];
      firestore.setDocument('appLive/notices', {'version': 1});
      await tester.pumpAndSettle();
      expect(shown(), Icons.error_outline_rounded);
    });

    testWidgets('blinks until opened, and again for a change', (tester) async {
      double opacity() => tester
          .widget<FadeTransition>(
            find
                .descendant(
                  of: find.byType(NoticeButton),
                  matching: find.byType(FadeTransition),
                )
                .first,
          )
          .opacity
          .value;
      Future<void> expectBlinking() async {
        final seen = <double>[];
        for (var i = 0; i < 20; i++) {
          await tester.pump(NoticeButton.blink ~/ 8);
          seen.add(opacity());
        }
        expect(seen.reduce(math.min), lessThan(0.3));
        expect(seen.reduce(math.max), greaterThan(0.95));
      }

      void expectStill() {
        expect(tester.hasRunningAnimations, isFalse);
        expect(opacity(), 1);
      }

      server.notices = [_notice()];
      await pump(tester, still: false);
      await expectBlinking();

      await open(tester);
      // One that comes while they're open is seen too.
      server.notices = [_notice(id: 4, title: 'Newer'), _notice()];
      firestore.setDocument('appLive/notices', {'version': 1});
      await tester.pumpAndSettle();
      expect(find.text('Newer'), findsOneWidget);
      await close(tester);
      expectStill();

      // Asked again, unchanged.
      firestore.setDocument('appLive/notices', {'version': 2});
      await tester.pumpAndSettle();
      expect(server.asked, hasLength(3));
      expectStill();

      // Changed.
      server.notices = [
        _notice(id: 4, title: 'Newer'),
        _notice(message: 'Later than planned.'),
      ];
      firestore.setDocument('appLive/notices', {'version': 3});
      await tester.pump();
      await tester.pump();
      await expectBlinking();
      await open(tester);
      await close(tester);
      expectStill();

      // Switched off, and back on.
      final before = server.notices;
      server.notices = [];
      firestore.setDocument('appLive/notices', {'version': 4});
      await tester.pumpAndSettle();
      expect(button, findsNothing);
      server.notices = before;
      firestore.setDocument('appLive/notices', {'version': 5});
      await tester.pump();
      await tester.pump();
      await expectBlinking();
    });

    testWidgets('stays still when animations are switched off', (tester) async {
      server.notices = [_notice()];
      // Settles.
      await pump(tester);
      expect(button, findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('are asked for every minute without Firestore', (tester) async {
      await pump(tester, realtime: false);
      server.notices = [_notice()];
      await tester.pump(const Duration(seconds: 50));
      expect(server.asked, hasLength(1));
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(find.byTooltip('Scheduled maintenance'), findsOneWidget);
      expect(server.asked, hasLength(2));
    });

    testWidgets('are asked for on coming back, not while away', (tester) async {
      await pump(tester, realtime: false);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(minutes: 5));
      expect(server.asked, hasLength(1));
      server.notices = [_notice()];
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(server.asked, hasLength(2));
      expect(find.byTooltip('Scheduled maintenance'), findsOneWidget);
    });

    testWidgets('stay when the server cannot be asked', (tester) async {
      server.notices = [_notice()];
      await pump(tester);
      for (final answer in [
        http.Response(jsonEncode({'success': false, 'error': 'No'}), 503),
        http.Response('<html>Sign in to this Wi-Fi</html>', 200),
        http.Response(jsonEncode({'success': true}), 200),
      ]) {
        server.instead = answer;
        await tester.pump(NoticeButton.every);
        await tester.pump();
        expect(find.byTooltip('Scheduled maintenance'), findsOneWidget);
      }
      expect(server.asked, hasLength(4));
    });

    testWidgets('are not put back by a slower, older answer', (tester) async {
      server.notices = [_notice()];
      await pump(tester);
      final late = Completer<void>();
      server.slow.add(late);
      firestore.setDocument('appLive/notices', {'version': 1});
      await tester.pump();
      server.notices = [];
      firestore.setDocument('appLive/notices', {'version': 2});
      await tester.pumpAndSettle();
      expect(server.asked, hasLength(3));
      expect(button, findsNothing);
      late.complete();
      await tester.pumpAndSettle();
      expect(button, findsNothing);
    });

    testWidgets('open their link', (tester) async {
      server.notices = [
        _notice(id: 1, linkUrl: 'https://bcqr.lk/a', linkLabel: 'Update now'),
        _notice(id: 2, linkUrl: 'https://bcqr.lk/b'),
        _notice(id: 3, linkUrl: 'javascript:alert(1)', linkLabel: 'Bad'),
      ];
      await pump(tester);
      await open(tester);
      expect(find.text('Bad'), findsNothing);
      expect(find.text('3 notices'), findsOneWidget);
      // Each opens, and closes them.
      await tester.tap(find.text('Update now'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      await open(tester);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(opened, [
        Uri.parse('https://bcqr.lk/a'),
        Uri.parse('https://bcqr.lk/b'),
      ]);
    });

    testWidgets('show one large, its link across, and Later below', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(1170, 2532)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      server.notices = [
        _notice(
          severity: 'info',
          title: 'Update available',
          message: 'A new version is ready.',
          linkUrl: 'https://bcqr.lk/app',
          linkLabel: 'Update now',
        ),
      ];
      await pump(tester);
      await open(tester);
      final box = tester.getRect(sheet);
      final update = tester.getRect(
        find.ancestor(
          of: find.text('Update now'),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
      );
      expect(update.width, greaterThan(box.width * 0.8));
      expect(
        tester.getCenter(find.text('Update available')).dx,
        moreOrLessEquals(box.center.dx, epsilon: 1),
      );
      expect(
        tester.getTopLeft(find.text('Later')).dy,
        greaterThan(update.bottom),
      );

      // One that can't be opened stays, and says so.
      opens = false;
      await tester.tap(find.text('Update now'));
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(find.text("Couldn't open bcqr.lk."), findsOneWidget);

      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(opened, isEmpty);
      expect(find.byTooltip('Update available'), findsOneWidget);
    });

    testWidgets('are blue, amber, red and green', (tester) async {
      server.notices = [
        for (final (i, severity) in NoticeSeverity.values.indexed)
          _notice(id: i, severity: severity.name, title: severity.name),
      ];
      double hue(Color? color) => HSLColor.fromColor(color!).hue;
      for (final theme in [AppTheme.light(), AppTheme.dark()]) {
        await pump(tester, theme: theme);
        final icon = tester.widget<Icon>(
          find.descendant(of: button, matching: find.byType(Icon)),
        );
        expect(hue(icon.color), anyOf(lessThan(10), greaterThan(350)));
        await open(tester);
        double shown(IconData icon) => hue(
          tester
              .widget<Icon>(
                find.descendant(of: sheet, matching: find.byIcon(icon)),
              )
              .color,
        );
        expect(shown(Icons.info_outline_rounded), inInclusiveRange(205, 225));
        expect(shown(Icons.warning_amber_rounded), inInclusiveRange(30, 45));
        expect(
          shown(Icons.error_outline_rounded),
          anyOf(lessThan(10), greaterThan(350)),
        );
        expect(
          shown(Icons.check_circle_outline_rounded),
          inInclusiveRange(130, 150),
        );
        await close(tester);
      }
    });
  });

  test('a change counts from the second value on', () async {
    final firestore = FakeRealtimeSource(signedInAs: 'me');
    final counts = <int>[];
    final listening = Realtime(
      firestore,
      phone: 'me',
      token: () async => null,
    ).noticeChanges().listen(counts.add);
    await pumpEventQueue();
    firestore.setDocument('appLive/notices', {'version': 8});
    await pumpEventQueue();
    expect(counts, [0, 1]);
    await listening.cancel();
  });
}
