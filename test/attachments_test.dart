import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chat_app/core/crypto/attachment_crypto.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/groups_repository.dart';
import 'package:chat_app/features/conversation/widgets/voice_note_view.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Uint8List _file(int length) =>
    Uint8List.fromList(List.generate(length, (i) => (i * 7) % 256));

void main() {
  group('AttachmentCrypto', () {
    test('uses Signal\'s layout and opens what it sealed', () async {
      final file = _file(100003);
      final sealed = await AttachmentCrypto.encrypt(file);
      expect(sealed.key, hasLength(64));
      expect(sealed.digest, hasLength(32));
      // iv ‖ padded ciphertext ‖ mac
      expect(sealed.blob, hasLength(16 + (file.length ~/ 16 + 1) * 16 + 32));

      // The MAC covers iv ‖ ciphertext with the second half of the key...
      final signedLength = sealed.blob.length - 32;
      final mac = await Hmac.sha256().calculateMac(
        sealed.blob.sublist(0, signedLength),
        secretKey: SecretKey(sealed.key.sublist(32)),
      );
      expect(mac.bytes, sealed.blob.sublist(signedLength));
      // ...and the digest the whole blob.
      expect((await Sha256().hash(sealed.blob)).bytes, sealed.digest);

      expect(
        await AttachmentCrypto.decrypt(
          sealed.blob,
          key: sealed.key,
          digest: sealed.digest,
        ),
        file,
      );
    });

    test('refuses a changed file or a wrong key', () async {
      final sealed = await AttachmentCrypto.encrypt(_file(5000));
      final changed = Uint8List.fromList(sealed.blob)..[40] ^= 1;
      await expectLater(
        AttachmentCrypto.decrypt(
          changed,
          key: sealed.key,
          digest: sealed.digest,
        ),
        throwsA(isA<AttachmentCryptoException>()),
      );
      // The digest matches, but the MAC needs the right key.
      final wrongKey = Uint8List.fromList(sealed.key)..[40] ^= 1;
      await expectLater(
        AttachmentCrypto.decrypt(
          sealed.blob,
          key: wrongKey,
          digest: sealed.digest,
        ),
        throwsA(isA<AttachmentCryptoException>()),
      );
    });
  });

  test('a voice note carries its waveform in the payload', () {
    const note = MessageAttachment(
      kind: AttachmentKind.voice,
      fileName: 'voice.m4a',
      mime: 'audio/mp4',
      size: 1200,
      durationSeconds: 3,
      waveform: [0, 25, 50, 100, 130],
    );
    final payload = note.toPayload();
    expect(payload['waveform'], isA<String>()); // base64, as small as can be
    final back = MessageAttachment.fromPayload(
      jsonDecode(jsonEncode(payload)) as Map<String, dynamic>,
    );
    expect(back.waveform, [0, 25, 50, 100, 100]);
    // Senders that write a plain list are read too; none is fine.
    expect(
      MessageAttachment.fromPayload({
        ...payload,
        'waveform': [10, 20],
      }).waveform,
      [10, 20],
    );
    expect(
      MessageAttachment.fromPayload({...payload}..remove('waveform')).waveform,
      isNull,
    );
  });

  test('a waveform is stretched or squeezed to the bars shown', () {
    expect(resampleWaveform([10, 90, 20, 40], bars: 2), [90, 40]);
    expect(resampleWaveform([10, 90], bars: 4), [10, 10, 90, 90]);
    expect(resampleWaveform([], bars: 3), [0, 0, 0]);
  });

  test('attachments upload encrypted and come back decrypted', () async {
    final root = await Directory.systemTemp.createTemp('attachments');
    addTearDown(() => root.delete(recursive: true));
    final stored = <String, Uint8List>{};
    final requests = <String>[];
    final api = ApiClient(
      baseUrl: 'https://chat.test/api',
      httpClient: MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        if (request.url.path == '/api/chats/c1/upload') {
          expect(request.headers['content-type'], contains('multipart'));
          final body = request.bodyBytes;
          expect(latin1.decode(body), contains('name="kind"\r\n\r\nimage'));
          // Only ciphertext leaves the phone.
          expect(latin1.decode(body), isNot(contains('PLAIN PHOTO BYTES')));
          stored['a1'] = _uploadedFile(body);
          return http.Response(
            jsonEncode({
              'success': true,
              'attachmentId': 'a1',
              'attachment': {'url': '/uploads/a1', 'kind': 'image'},
            }),
            200,
          );
        }
        if (request.url.path == '/uploads/a1') {
          expect(request.headers['authorization'], 'Bearer token');
          return http.Response.bytes(stored['a1']!, 200);
        }
        return http.Response('{}', 404);
      }),
    )..token = 'token';
    final sender = AttachmentRepository(
      api,
      root: () async => Directory('${root.path}/sender'),
    );
    final receiver = AttachmentRepository(
      api,
      root: () async => Directory('${root.path}/receiver'),
    );

    final photo = Uint8List.fromList(utf8.encode('PLAIN PHOTO BYTES' * 100));
    final path = await sender.keep('m1', 'photo.jpg', photo);
    final uploaded = await sender.upload(
      'c1',
      MessageAttachment(
        kind: AttachmentKind.image,
        fileName: 'photo.jpg',
        width: 1600,
        height: 1200,
        thumbnail: 'dGh1bWI=',
        localPath: path,
      ),
    );
    expect(uploaded.id, 'a1');
    expect(uploaded.thumbnail, 'dGh1bWI=');
    expect(uploaded.url, '/uploads/a1');
    expect(base64Decode(uploaded.key!), hasLength(64));

    // Another phone gets the key and digest inside the message.
    final received = MessageAttachment.fromPayload(
      uploaded.toPayload(),
      server: {'attachmentId': 'a1', 'url': '/uploads/a1', 'kind': 'image'},
    );
    expect(received.thumbnail, 'dGh1bWI=');
    expect(received.aspectRatio, closeTo(4 / 3, 0.01));
    final file = await receiver.open('m1', received);
    expect(await file.readAsBytes(), photo);
    expect(file.path, endsWith('/m1/photo.jpg'));

    // Kept: opening again doesn't download again.
    final downloads = requests.where((r) => r.contains('/uploads/')).length;
    await receiver.open('m1', received);
    expect(
      requests.where((r) => r.contains('/uploads/')),
      hasLength(downloads),
    );

    await receiver.forget('m1');
    expect(await receiver.existing('m1'), isNull);
  });

  test('photos sent together go up in one request, in order', () async {
    final root = await Directory.systemTemp.createTemp('attachments');
    addTearDown(() => root.delete(recursive: true));
    late String body;
    final api = ApiClient(
      baseUrl: 'https://chat.test/api',
      httpClient: MockClient((request) async {
        expect(request.url.path, '/api/chats/c1/upload/multiple');
        body = latin1.decode(request.bodyBytes);
        return http.Response(
          jsonEncode({
            'success': true,
            'count': 3,
            'attachments': [
              {'attachmentId': 'a1', 'url': '/uploads/a1', 'kind': 'image'},
              {'attachmentId': 'a2', 'url': '/uploads/a2', 'kind': 'video'},
              {'id': 'a3', 'url': '/uploads/a3', 'kind': 'image'},
            ],
          }),
          200,
        );
      }),
    );
    final files = AttachmentRepository(api, root: () async => root);
    final kinds = [
      AttachmentKind.image,
      AttachmentKind.video,
      AttachmentKind.image,
    ];
    final picked = [
      for (final (i, kind) in kinds.indexed)
        MessageAttachment(
          kind: kind,
          fileName: 'p$i.jpg',
          localPath: await files.keep(
            'm$i',
            'p$i.jpg',
            Uint8List.fromList(utf8.encode('PLAIN $i' * 50)),
          ),
        ),
    ];

    final uploaded = await files.uploadAll('c1', picked);

    expect([for (final file in uploaded) file.id], ['a1', 'a2', 'a3']);
    expect(uploaded[1].url, '/uploads/a2');
    expect(uploaded.map((file) => file.key), everyElement(isNotNull));
    expect(uploaded.map((file) => file.key).toSet(), hasLength(3));
    // `files` and `kinds` repeated, in the same order; only ciphertext.
    expect('name="files"'.allMatches(body), hasLength(3));
    final sent = RegExp(
      r'name="kinds"\r\n\r\n(\w+)',
    ).allMatches(body).map((m) => m.group(1));
    expect(sent, ['image', 'video', 'image']);
    expect(body, isNot(contains('PLAIN')));
  });

  group('GroupsRepository', () {
    test('sends members as a JSON array in a string', () async {
      late String body;
      final api = ApiClient(
        httpClient: MockClient((request) async {
          body = latin1.decode(request.bodyBytes);
          return http.Response(
            jsonEncode({'success': true, 'groupId': 'g1'}),
            200,
          );
        }),
      );
      final id = await GroupsRepository(
        api,
      ).create(name: ' Team ', members: ['+94771234568', '+94771234569']);
      expect(id, 'g1');
      expect(body, contains('name="name"\r\n\r\nTeam\r\n'));
      expect(
        body,
        contains('name="members"\r\n\r\n["+94771234568","+94771234569"]'),
      );
    });

    test('names the numbers that aren\'t on ChatWBee', () async {
      final api = ApiClient(
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'success': false,
              'error': 'Some numbers are not registered',
              'unregistered': ['+94770000009'],
            }),
            400,
          ),
        ),
      );
      await expectLater(
        GroupsRepository(api).create(name: 'Team', members: ['+94770000009']),
        throwsA(
          isA<UnregisteredMembersException>().having(
            (e) => e.toString(),
            'message',
            "+94770000009 isn't on ChatWBee yet.",
          ),
        ),
      );
    });

    test('reads a group and its admins', () async {
      final api = ApiClient(
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'success': true,
              'group': {
                'groupId': 'g1',
                'groupName': 'Team',
                'adminOnlyMessaging': true,
                'createdBy': '+94771234567',
                'members': [
                  {'userId': '+94771234567', 'role': 'admin', 'name': 'Me'},
                  {'userId': '+94771234568', 'role': 'member', 'name': ''},
                ],
              },
            }),
            200,
          ),
        ),
      );
      final group = await GroupsRepository(api).details('g1');
      expect(group.name, 'Team');
      expect(group.adminOnlyMessaging, isTrue);
      expect(group.adminCount, 1);
      expect(group.member('+94771234568')!.user.name, '+94771234568');
    });
  });
}

/// The `file` part of a multipart body.
Uint8List _uploadedFile(Uint8List body) {
  final text = latin1.decode(body);
  final header = text.indexOf('name="file"');
  final start = text.indexOf('\r\n\r\n', header) + 4;
  final end = text.indexOf('\r\n--', start);
  return Uint8List.fromList(body.sublist(start, end));
}
