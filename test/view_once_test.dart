import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chat_app/core/crypto/attachment_crypto.dart';
import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/attachment_repository.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:chat_app/data/repositories/e2ee_repository.dart';
import 'package:chat_app/data/sources/session_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _me = '+94771234567';
const _nimal = '+94770000001';

final _account = Account(
  user: const User(id: _me, name: 'Me'),
  status: AccountStatus.approved,
  device: const DeviceStatus(
    signalDeviceId: 1,
    role: DeviceRole.primary,
    pinStatus: PinStatus.unlocked,
  ),
);

/// Encryption without Signal: what each message decrypts to, and what it
/// was asked.
class _E2ee extends E2eeRepository {
  _E2ee()
    : super(
        api: ApiClient(),
        sessionStorage: SessionStorage(),
        storeVault: MemoryVault(),
        cacheVault: MemoryVault(),
      );

  final payloads = <String, Map<String, dynamic>>{};
  final asked = <({int? device, bool remember, Object? envelope})>[];
  final sent = <({String messageId, bool viewOnce, String type})>[];

  @override
  Future<Map<String, dynamic>?> decrypt(
    Account account, {
    required String chatId,
    required String messageId,
    required String senderId,
    int? senderSignalDeviceId,
    Map<String, dynamic>? envelope,
    Map<String, dynamic>? history,
    String? editedAt,
    bool anyVersion = false,
    Future<Map<String, dynamic>?> Function()? fetchHistory,
    bool remember = true,
  }) async {
    asked.add((
      device: senderSignalDeviceId,
      remember: remember,
      envelope: envelope,
    ));
    return payloads[messageId];
  }

  @override
  Future<SentMessage> send(
    Account account, {
    required String chatId,
    required String messageId,
    required Map<String, dynamic> payload,
    String type = 'text',
    String? replyToMessageId,
    List<String> attachmentIds = const [],
    List<String> mentions = const [],
    bool viewOnce = false,
  }) async {
    sent.add((messageId: messageId, viewOnce: viewOnce, type: type));
    return SentMessage(messageId, 7, DateTime(2026, 12, 17, 10));
  }
}

/// The server: [open] answers `POST …/open`; files are served from
/// [files].
class _Server {
  (int, Map<String, dynamic>) open = (200, const {});
  final files = <String, Uint8List>{};
  final opened = <String>[];

  ApiClient client() => ApiClient(
    baseUrl: 'https://test/api',
    httpClient: MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'POST' && path.endsWith('/open')) {
        opened.add(path);
        return http.Response(jsonEncode(open.$2), open.$1);
      }
      final file = files[path];
      if (request.method == 'GET' && file != null) {
        return http.Response.bytes(file, 200);
      }
      return http.Response(jsonEncode({'success': false}), 404);
    }),
  )..token = 'session';
}

Message _card(String id, {AttachmentKind? kind}) {
  final viewOnce = ViewOnce(kind: kind, senderDevice: 3);
  return Message(
    id: id,
    text: viewOnce.preview,
    time: DateTime(2026, 12, 17, 9),
    isMe: false,
    senderId: _nimal,
    kind: MessageKind.viewOnce,
    viewOnce: viewOnce,
  );
}

void main() {
  late Directory kept;
  late Directory brief;
  late _Server server;
  late _E2ee e2ee;
  late AttachmentRepository files;
  late ChatWBeeChatRepository chats;

  setUp(() async {
    kept = await Directory.systemTemp.createTemp('view-once-kept');
    brief = await Directory.systemTemp.createTemp('view-once-brief');
    server = _Server();
    e2ee = _E2ee();
    final api = server.client();
    files = AttachmentRepository(
      api,
      root: () async => kept,
      briefRoot: () async => brief,
    );
    chats = ChatWBeeChatRepository(
      api: api,
      e2ee: e2ee,
      attachments: files,
      account: () => _account,
    );
  });

  tearDown(() async {
    for (final folder in [kept, brief]) {
      if (await folder.exists()) await folder.delete(recursive: true);
    }
  });

  group('the message', () {
    test('says what it is, never what it holds', () {
      expect(ViewOnce.ofType('image').preview, '📷 View once photo');
      expect(ViewOnce.ofType('video').preview, '🎥 View once video');
      expect(ViewOnce.ofType('voice').preview, '🎤 View once voice message');
      expect(ViewOnce.ofType('text').preview, 'View once message');
      expect(ViewOnce.ofType('text').label, 'Message');
      expect(ViewOnce.allows(AttachmentKind.file), isFalse);

      final sending = Message(
        id: 'p1',
        text: 'Our beach',
        time: DateTime(2026, 12, 17),
        isMe: true,
        status: MessageStatus.sending,
        attachment: const MessageAttachment(
          kind: AttachmentKind.image,
          localPath: '/kept/p1/beach.jpg',
        ),
        viewOnce: const ViewOnce(kind: AttachmentKind.image),
      );
      expect(sending.type, 'image');
      expect(sending.isViewOnce, isTrue);
      expect(sending.isReadable, isFalse); // no copy, forward or edit
      expect(sending.preview, '📷 View once photo');

      final sealed = sending.copyWith(status: MessageStatus.sent).sealed();
      expect(sealed.kind, MessageKind.viewOnce);
      expect(sealed.attachment, isNull);
      expect(sealed.text, '📷 View once photo');
      expect(sealed.type, 'image');
      expect(sealed.hasTicks, isTrue);
      expect(ReplyTo.of(sealed).preview, '📷 View once photo');

      // Deleted, it's like any other.
      final deleted = sealed.copyWith(
        text: Message.deletedText,
        kind: MessageKind.deleted,
      );
      expect(deleted.isViewOnce, isFalse);
      expect(deleted.preview, Message.deletedText);
    });
  });

  group('opening', () {
    test("a photo: decrypted, its file downloaded, and kept nowhere", () async {
      final photo = Uint8List.fromList(List.generate(300, (i) => i % 256));
      final encrypted = await AttachmentCrypto.encrypt(photo);
      server.files['/uploads/a1'] = encrypted.blob;
      server.open = (
        200,
        {
          'envelope': {'type': 'whisper', 'content': 'AAEC'},
          'history': null,
          'attachments': [
            {'attachmentId': 'a1', 'url': '/uploads/a1', 'kind': 'image'},
          ],
        },
      );
      e2ee.payloads['v1'] = {
        'text': 'Look!',
        'attachment': {
          'id': 'a1',
          'kind': 'image',
          'key': base64Encode(encrypted.key),
          'digest': base64Encode(encrypted.digest),
          'fileName': 'beach.jpg',
        },
      };

      final content = await chats.openViewOnce(
        'c1',
        _card('v1', kind: AttachmentKind.image),
      );
      expect(server.opened, ['/api/chats/c1/messages/v1/open']);
      expect(content.text, 'Look!');
      expect(content.attachment?.kind, AttachmentKind.image);
      expect(content.bytes, photo);
      // The sender's device from the message, as the answer doesn't say;
      // and the payload isn't remembered.
      expect(e2ee.asked.single.device, 3);
      expect(e2ee.asked.single.remember, isFalse);
      expect(await kept.list().toList(), isEmpty);
      expect(await brief.list().toList(), isEmpty);
    });

    test('a video, for its player, only until it closes', () async {
      final video = Uint8List.fromList([1, 2, 3, 4]);
      const attachment = MessageAttachment(
        kind: AttachmentKind.video,
        fileName: 'clip.mp4',
      );
      final file = await files.holdBriefly('v2', attachment, video);
      expect(file.path, startsWith(brief.path));
      expect(await file.readAsBytes(), video);
      await files.dropBrief('v2');
      expect(await file.exists(), isFalse);
      // Left behind when the app closed while one played.
      await files.holdBriefly('v3', attachment, video);
      await files.dropBrief();
      expect(await brief.exists(), isFalse);
    });

    test("what the server answers when it can't be shown", () async {
      Future<ViewOnceException> fails(int status) async {
        server.open = (status, {'success': false, 'error': 'No'});
        try {
          await chats.openViewOnce('c1', _card('v1'));
        } on ViewOnceException catch (e) {
          return e;
        }
        fail('$status opened it');
      }

      // Opened already, here or on another device.
      final gone = await fails(410);
      expect(gone.used, isTrue);
      expect(gone.message, 'You already opened this.');
      // Nothing this device can read: the one time isn't used up.
      final elsewhere = await fails(409);
      expect(elsewhere.used, isFalse);
      expect(elsewhere.message, contains('another of your devices'));
      expect((await fails(404)).used, isTrue);
      expect((await fails(403)).used, isFalse);
      expect(e2ee.asked, isEmpty);

      // Other failures, e.g. offline, are as they are: try again.
      server.open = (500, {'success': false, 'error': 'Server error'});
      await expectLater(
        chats.openViewOnce('c1', _card('v1')),
        throwsA(isA<ApiException>()),
      );
    });

    test("opened but unreadable, or its file gone: it can't be tried "
        'again', () async {
      server.open = (200, {'envelope': null, 'history': null});
      await expectLater(
        chats.openViewOnce('c1', _card('v1')),
        throwsA(isA<ViewOnceException>().having((e) => e.used, 'used', true)),
      );

      server.open = (
        200,
        {
          'envelope': {'type': 'whisper', 'content': 'AAEC'},
          'attachments': [
            {'attachmentId': 'a1', 'url': '/uploads/gone', 'kind': 'image'},
          ],
        },
      );
      e2ee.payloads['v2'] = {
        'attachment': {
          'id': 'a1',
          'kind': 'image',
          'key': 'AA==',
          'digest': 'AA==',
        },
      };
      await expectLater(
        chats.openViewOnce('c1', _card('v2', kind: AttachmentKind.image)),
        throwsA(
          isA<ViewOnceException>()
              .having((e) => e.used, 'used', true)
              .having((e) => e.message, 'message', contains('downloaded')),
        ),
      );
    });

    test("the sender can't open their own", () async {
      final mine = Message(
        id: 'v1',
        text: 'View once message',
        time: DateTime(2026, 12, 17),
        isMe: true,
        senderId: _me,
        kind: MessageKind.viewOnce,
        viewOnce: const ViewOnce(),
      );
      await expectLater(
        chats.openViewOnce('c1', mine),
        throwsA(isA<ViewOnceException>()),
      );
      expect(server.opened, isEmpty);
    });
  });

  group('receiving', () {
    test('comes as a card, with nothing to decrypt', () async {
      final api = ApiClient(
        baseUrl: 'https://test/api',
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'success': true,
              'message': {
                'messageId': 'v1',
                'senderId': _nimal,
                'senderSignalDeviceId': 2,
                'type': 'voice',
                'timestamp': '2026-12-17T09:00:00Z',
                'envelope': null,
                'history': null,
                'viewOnce': true,
                'viewOnceOpened': false,
              },
            }),
            200,
          ),
        ),
      );
      final received = await ChatWBeeChatRepository(
        api: api,
        e2ee: e2ee,
        attachments: files,
        account: () => _account,
      ).fetchMessage('c1', 'v1');
      expect(received?.kind, MessageKind.viewOnce);
      expect(received?.viewOnce?.kind, AttachmentKind.voice);
      expect(received?.viewOnce?.senderDevice, 2);
      expect(received?.preview, '🎤 View once voice message');
      expect(e2ee.asked, isEmpty);
    });
  });

  group('sending', () {
    test('says so to the server, and the file goes from this phone', () async {
      final path = await files.keep('p1', 'beach.jpg', Uint8List(3));
      final sent = await chats.send(
        'c1',
        Message(
          id: 'p1',
          text: 'Our beach',
          time: DateTime(2026, 12, 17),
          isMe: true,
          status: MessageStatus.sending,
          attachment: MessageAttachment(
            kind: AttachmentKind.image,
            id: 'a1',
            key: 'k',
            digest: 'd',
            localPath: path,
          ),
          viewOnce: const ViewOnce(kind: AttachmentKind.image),
        ),
      );
      expect(e2ee.sent.single, (
        messageId: 'p1',
        viewOnce: true,
        type: 'image',
      ));
      expect(await File(path).exists(), isFalse);
      expect(sent.kind, MessageKind.viewOnce);
      expect(sent.attachment, isNull);
      expect(sent.text, isNot(contains('beach')));
      expect(sent.status, MessageStatus.sent);
      expect(sent.cursor, 7);

      // Others stay.
      final other = await files.keep('p2', 'cat.jpg', Uint8List(3));
      await chats.send(
        'c1',
        Message(
          id: 'p2',
          text: '',
          time: DateTime(2026, 12, 17),
          isMe: true,
          attachment: MessageAttachment(
            kind: AttachmentKind.image,
            id: 'a2',
            localPath: other,
          ),
        ),
      );
      expect(e2ee.sent.last.viewOnce, isFalse);
      expect(await File(other).exists(), isTrue);
    });

    test('a text: sent with its words, then only a card is left', () async {
      final sent = await chats.send(
        'c1',
        Message(
          id: 't1',
          text: 'The code is 4321',
          time: DateTime(2026, 12, 17),
          isMe: true,
          status: MessageStatus.sending,
          viewOnce: const ViewOnce(),
        ),
      );
      expect(e2ee.sent.single, (messageId: 't1', viewOnce: true, type: 'text'));
      expect(sent.kind, MessageKind.viewOnce);
      expect(sent.text, 'View once message');
      expect(sent.isViewOnce, isTrue);
      expect(sent.status, MessageStatus.sent);
    });
  });
}
