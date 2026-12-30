import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/notifications/push_notification_service.dart';
import 'package:chat_app/data/models/call_models.dart';
import 'package:chat_app/features/calls/services/background_ringing.dart';
import 'package:chat_app/features/calls/services/call_alerts.dart';
import 'package:flutter_test/flutter_test.dart';

import 'call_fakes.dart';

/// The server: [status] is what it says of the call.
class _Calls extends FakeCallsRepository {
  String status = 'ringing';
  final declineErrors = <Object>[];

  @override
  Future<(CallInfo, List<CallParticipantInfo>)> details(String callId) async =>
      (CallInfo(callId: callId, status: status), <CallParticipantInfo>[]);

  @override
  Future<bool> ringing(String callId) async {
    await super.ringing(callId);
    return status == 'ringing';
  }

  @override
  Future<void> decline(String callId) async {
    await super.decline(callId);
    if (declineErrors.isNotEmpty) throw declineErrors.removeAt(0);
  }
}

/// An Android phone with the app closed.
void main() {
  late FakeCallAlerts alerts;
  late _Calls calls;
  late BackgroundRinging ringing;

  /// In the test itself, so its clock runs the listeners too.
  void start() {
    alerts = FakeCallAlerts();
    calls = _Calls();
    ringing = BackgroundRinging(alerts, () async => calls);
  }

  Future<void> push(String type) => ringing.onPush(
    PushEvent.fromData({
      'msg_type': type,
      'callId': 'c1',
      'chatId': 'chat-1',
      'callerId': '+94771234568',
      'callerName': 'Kasun Silva',
    }),
  );

  /// Until the ringing checks have ended.
  Future<void> settle(WidgetTester tester) =>
      tester.pump(CallKitAlerts.checkEvery);

  testWidgets('a call rings, and the caller hears that it does', (
    tester,
  ) async {
    start();
    await push('20');
    await tester.pump();
    expect(alerts.log, ['ring c1']);
    expect(calls.log, ['ringing c1']);
    await push('25');
    await settle(tester);
  });

  testWidgets('declined, the server is told, and a repeated push does not '
      'ring again', (tester) async {
    start();
    await push('20');
    await tester.pump();
    alerts.act(const CallDeclined('c1'));
    await tester.pump();
    expect(calls.log, ['ringing c1', 'decline c1']);

    await push('20');
    await settle(tester);
    expect(alerts.log, ['ring c1']);
    expect(calls.log, ['ringing c1', 'decline c1']);
  });

  testWidgets('declining is tried again without a connection', (tester) async {
    start();
    calls.declineErrors.add(const ApiException("Can't reach ChatWBee."));
    await push('20');
    await tester.pump();
    alerts.act(const CallDeclined('c1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(calls.log, ['ringing c1', 'decline c1', 'decline c1']);
    await settle(tester);
  });

  testWidgets('the caller hangs up: it stops, and is not declined', (
    tester,
  ) async {
    start();
    await push('20');
    await tester.pump();
    await push('23');
    // The system UI says "declined" for that too.
    alerts.act(const CallDeclined('c1'));
    await settle(tester);
    expect(alerts.log, ['ring c1', 'missed c1']);
    expect(calls.log, ['ringing c1']);
  });

  testWidgets('the caller hangs up and the push never comes', (tester) async {
    start();
    await push('20');
    await tester.pump();
    calls.status = 'ended';
    await settle(tester);
    expect(alerts.log, ['ring c1', 'missed c1']);
  });

  testWidgets('a push that comes after the call stops at once', (tester) async {
    start();
    calls.status = 'ended';
    await push('20');
    await tester.pump();
    expect(alerts.log, ['ring c1', 'missed c1']);
  });

  testWidgets('answered on another phone, or in the app: not declined', (
    tester,
  ) async {
    start();
    await push('20');
    await tester.pump();
    ringing.takenOver('c1');
    alerts.act(const CallDeclined('c1'));
    await tester.pump();
    await push('27');
    await settle(tester);
    expect(calls.log, ['ringing c1']);
    expect(alerts.log, ['ring c1', 'end c1']);
  });
}
