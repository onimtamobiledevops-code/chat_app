import 'dart:convert';
import 'dart:io';

import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/features/share_in/share_sender.dart';
import 'package:chat_app/features/share_in/shared_in.dart';
import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// What other apps share with ChatWBee comes from the phone
/// (ShareInActivity on Android, the share extension on iOS) over
/// `chatwbee/shared_in`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/shared_in_unit');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final now = DateTime(2026, 12, 29, 15);

  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('shared_in'));
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  });

  /// The phone answers `take` with [batch], once.
  void phoneHas(Map<String, Object?>? batch) {
    var taken = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'take');
      if (taken) return null;
      taken = true;
      return batch;
    });
  }

  File file(String name) =>
      File('${folder.path}/$name')..writeAsStringSync(name);

  test('a share is read as the phone says it, once', () async {
    final photo = file('beach.jpg');
    phoneHas({
      'files': [
        {
          'path': photo.path,
          'name': 'beach.jpg',
          'mime': 'image/jpeg',
          'size': 9,
        },
        // Nothing to read: left out.
        {'name': 'lost.pdf'},
        {'path': '${folder.path}/Report', 'mime': ''},
      ],
      'text': 'From the trip',
      'tooBig': 1,
      'at': now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
    });
    final inbox = SharedInbox(channel);
    addTearDown(inbox.close);
    final batch = await withClock(Clock.fixed(now), inbox.take);
    expect(batch, isNotNull);
    expect(batch!.files, [
      (path: photo.path, name: 'beach.jpg', mime: 'image/jpeg', size: 9),
      (path: '${folder.path}/Report', name: 'Report', mime: null, size: 0),
    ]);
    expect(batch.text, 'From the trip');
    expect(batch.tooBig, 1);
    expect(batch.at, now.subtract(const Duration(minutes: 5)));
    // Taken: not again.
    expect(await withClock(Clock.fixed(now), inbox.take), isNull);
  });

  test('one shared over an hour ago is let go of, not sent', () async {
    final photo = file('old.jpg');
    phoneHas({
      'files': [
        {'path': photo.path, 'name': 'old.jpg', 'mime': 'image/jpeg'},
      ],
      'at': now.subtract(const Duration(minutes: 61)).millisecondsSinceEpoch,
    });
    final inbox = SharedInbox(channel);
    addTearDown(inbox.close);
    expect(await withClock(Clock.fixed(now), inbox.take), isNull);
    expect(photo.existsSync(), isFalse);
  });

  test(
    'nothing shared, or no phone to ask (tests, desktop): nothing',
    () async {
      phoneHas({'files': <Object?>[], 'text': '  ', 'tooBig': 0});
      final inbox = SharedInbox(channel);
      addTearDown(inbox.close);
      expect(await inbox.take(), isNull);

      final none = SharedInbox(const MethodChannel('test/nobody'));
      addTearDown(none.close);
      expect(await none.take(), isNull);
    },
  );

  test('the phone says when something is shared while the app runs', () async {
    final inbox = SharedInbox(channel);
    addTearDown(inbox.close);
    final came = <void>[];
    final listening = inbox.arrivals.listen(came.add);
    addTearDown(listening.cancel);
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('pending')),
      (_) {},
    );
    await Future<void>.delayed(Duration.zero);
    expect(came, hasLength(1));
  });

  test("its copies go once it's sent or not wanted", () async {
    final a = file('a.jpg');
    final b = file('b.pdf');
    final batch = SharedInBatch(
      files: [
        (path: a.path, name: 'a.jpg', mime: 'image/jpeg', size: 5),
        (path: b.path, name: 'b.pdf', mime: 'application/pdf', size: 5),
        (
          path: '${folder.path}/gone.txt',
          name: 'gone.txt',
          mime: null,
          size: 0,
        ),
      ],
      at: now,
    );
    final inbox = SharedInbox(channel);
    addTearDown(inbox.close);
    await inbox.discard(batch);
    expect(a.existsSync(), isFalse);
    expect(b.existsSync(), isFalse);
  });

  test('a shared file is picked as in a chat: by its type, a photo that '
      "can't be shown goes as a file, and none over 25 MB", () async {
    final inbox = SharedInbox(channel);
    addTearDown(inbox.close);
    final notes = file('notes.txt');
    final pick = await inbox.pick((
      path: notes.path,
      name: 'notes.txt',
      mime: null,
      size: 9,
    ));
    expect(pick.mime, 'text/plain');
    expect(pick.picked.kind, AttachmentKind.file);
    expect(await pick.picked.read(), utf8.encode('notes.txt'));

    final broken = file('broken.jpg');
    final photo = await inbox.pick((
      path: broken.path,
      name: 'broken.jpg',
      mime: 'image/jpeg',
      size: 10,
    ));
    expect(photo.picked.kind, AttachmentKind.file);
    expect(photo.mime, 'image/jpeg');

    final song = file('song.mp3');
    final audio = await inbox.pick((
      path: song.path,
      name: 'song.mp3',
      mime: 'audio/mpeg',
      size: 8,
    ));
    expect(audio.picked.kind, AttachmentKind.audio);

    final big = File('${folder.path}/big.bin')
      ..writeAsBytesSync(List.filled(25 * 1024 * 1024 + 1, 0));
    await expectLater(
      inbox.pick((path: big.path, name: 'big.bin', mime: null, size: 0)),
      throwsA(SharedInbox.tooBig),
    );
  });

  test('long words go in as many messages as they need', () {
    final batch = SharedInBatch(at: now);
    expect(ShareOutgoing(batch: batch, text: '  Hi  ').textParts, ['Hi']);
    expect(ShareOutgoing(batch: batch, text: ' ').textParts, isEmpty);
    final long = 'අ' * (Message.maxTextBytes ~/ 3 + 10);
    final parts = ShareOutgoing(batch: batch, text: long).textParts;
    expect(parts, hasLength(2));
    expect(parts.join(), long);
    for (final part in parts) {
      expect(Message.fits(part), isTrue);
    }
  });
}
