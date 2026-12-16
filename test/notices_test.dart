import 'dart:async';
import 'dart:convert';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/theme/app_theme.dart';
import 'package:chat_app/core/utils/format.dart';
import 'package:chat_app/data/models/notice_models.dart';
import 'package:chat_app/features/links/link_previews.dart';
import 'package:chat_app/features/notices/notice_banners.dart';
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

  group('the banners', () {
    late _Server server;
    late FakeRealtimeSource firestore;
    late List<Uri> opened;
    setUp(() {
      server = _Server();
      firestore = FakeRealtimeSource(signedInAs: 'me');
      opened = [];
    });

    Future<void> pump(
      WidgetTester tester, {
      bool realtime = true,
      ThemeData? theme,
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
              opened.add(url);
              return true;
            }),
          ],
          child: MaterialApp(
            theme: theme ?? AppTheme.light(),
            home: const Scaffold(
              body: SingleChildScrollView(child: NoticeBanners()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('are asked for without signing in, for this platform', (
      tester,
    ) async {
      server.notices = [_notice()];
      await pump(tester);
      expect(find.text('Scheduled maintenance'), findsOneWidget);
      expect(find.text('Back soon.'), findsOneWidget);
      // No link: no button, and nothing to close it with.
      expect(find.bySubtype<ButtonStyleButton>(), findsNothing);
      expect(find.byType(IconButton), findsNothing);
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
      expect(find.byType(Icon), findsNothing);
      // Firestore's first value isn't a change.
      expect(server.asked, hasLength(1));

      server.notices = [
        _notice(id: 4, title: 'Newer', severity: 'critical'),
        _notice(),
      ];
      firestore.setDocument('appLive/notices', {'version': 1});
      await tester.pumpAndSettle();
      expect(server.asked, hasLength(2));
      expect(
        tester.getTopLeft(find.text('Newer')).dy,
        lessThan(tester.getTopLeft(find.text('Scheduled maintenance')).dy),
      );

      server.notices = [_notice(message: 'Later than planned.')];
      firestore.setDocument('appLive/notices', {'version': 2});
      await tester.pumpAndSettle();
      expect(find.text('Newer'), findsNothing);
      expect(find.text('Later than planned.'), findsOneWidget);

      server.notices = [];
      firestore.setDocument('appLive/notices', {'version': 3});
      await tester.pumpAndSettle();
      expect(find.byType(Icon), findsNothing);
    });

    testWidgets('are asked for every minute without Firestore', (tester) async {
      await pump(tester, realtime: false);
      server.notices = [_notice()];
      await tester.pump(const Duration(seconds: 50));
      expect(server.asked, hasLength(1));
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(find.text('Scheduled maintenance'), findsOneWidget);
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
      expect(find.text('Scheduled maintenance'), findsOneWidget);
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
        await tester.pump(NoticeBanners.every);
        await tester.pump();
        expect(find.text('Scheduled maintenance'), findsOneWidget);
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
      expect(find.text('Scheduled maintenance'), findsNothing);
      late.complete();
      await tester.pumpAndSettle();
      expect(find.text('Scheduled maintenance'), findsNothing);
    });

    testWidgets('open their link', (tester) async {
      server.notices = [
        _notice(id: 1, linkUrl: 'https://bcqr.lk/a', linkLabel: 'Update now'),
        _notice(id: 2, linkUrl: 'https://bcqr.lk/b'),
        _notice(id: 3, linkUrl: 'javascript:alert(1)', linkLabel: 'Bad'),
      ];
      await pump(tester);
      expect(find.text('Bad'), findsNothing);
      await tester.tap(find.text('Update now'));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(opened, [
        Uri.parse('https://bcqr.lk/a'),
        Uri.parse('https://bcqr.lk/b'),
      ]);
    });

    testWidgets('are blue, amber, red and green', (tester) async {
      server.notices = [
        for (final (i, severity) in NoticeSeverity.values.indexed)
          _notice(id: i, severity: severity.name, title: severity.name),
      ];
      for (final theme in [AppTheme.light(), AppTheme.dark()]) {
        await pump(tester, theme: theme);
        double hue(String title) => HSLColor.fromColor(
          tester.widget<Text>(find.text(title)).style!.color!,
        ).hue;
        expect(hue('info'), inInclusiveRange(205, 225));
        expect(hue('warning'), inInclusiveRange(30, 45));
        expect(hue('critical'), anyOf(lessThan(10), greaterThan(350)));
        expect(hue('success'), inInclusiveRange(130, 150));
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
