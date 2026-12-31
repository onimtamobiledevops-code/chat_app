@TestOn('mac-os')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:chat_app/core/crypto/e2ee_store.dart';
import 'package:chat_app/core/crypto/vault.dart';
import 'package:chat_app/core/utils/text_format.dart';
import 'package:chat_app/data/models/call_key.dart';
import 'package:chat_app/data/models/models.dart';
import 'package:chat_app/data/repositories/chat_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

/// The iPhone's Notification Service Extension (ios/NotificationService)
/// reads messages in Swift, from the keys the app leaves it. This builds
/// that code for this Mac and lets it read what the app's own library
/// wrote.
void main() {
  late Directory folder;
  late String reader;
  var hasSwift = true;

  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('chatwbee-ios-test');
    reader = '${folder.path}/reader';
    if ((await Process.run('xcrun', ['--find', 'swiftc'])).exitCode != 0) {
      hasSwift = false;
      return;
    }
    const extension = 'ios/NotificationService';
    final built = await Process.run('xcrun', [
      'swiftc',
      '-o',
      reader,
      '$extension/SignalReader.swift',
      '$extension/MessagePreview.swift',
      '$extension/PushKeys.swift',
      'test/ios/main.swift',
    ]);
    expect(built.exitCode, 0, reason: '${built.stdout}${built.stderr}');
  });

  tearDownAll(() => folder.delete(recursive: true));

  Future<Map<String, dynamic>> run({
    List<Map<String, Object?>> messages = const [],
    List<String> texts = const [],
    List<Map<String, Object?>> previews = const [],
    List<String?> viewOnceTypes = const [],
    Map<String, dynamic> keys = const {'identity': 'abc'},
  }) async {
    FlutterSecureStorage.setMockInitialValues({});
    await EncryptedFileVault(
      'push-keys',
      folder: () async => folder,
    ).write(keys);
    final process = await Process.start(reader, const []);
    process.stdin.add(
      utf8.encode(
        jsonEncode({
          'messages': messages,
          'texts': texts,
          'previews': previews,
          'viewOnceTypes': viewOnceTypes,
          'vault': {
            'file': '${folder.path}/push-keys.vault',
            'key': await const FlutterSecureStorage().read(
              key: 'chatwbee.vault.push-keys',
            ),
          },
        }),
      ),
    );
    final errors = process.stderr.transform(utf8.decoder).join();
    final output = process.stdout.transform(utf8.decoder).join();
    await process.stdin.close();
    expect(await process.exitCode, 0, reason: await errors);
    return jsonDecode(await output) as Map<String, dynamic>;
  }

  test('reads what the app could, and leaves the app its sessions', () async {
    if (!hasSwift) return markTestSkipped('No Swift compiler');
    const alice = SignalProtocolAddress('+94770000001', 1);
    const bob = SignalProtocolAddress('+94770000002', 1);

    Future<E2eeStore> phone(String owner, {JsonVault? pushVault}) async {
      final store = await E2eeStore.open(MemoryVault(), pushVault: pushVault);
      store.ownerUserId = owner;
      store.setIdentity(
        generateIdentityKeyPair(),
        generateRegistrationId(false),
      );
      for (final key in generatePreKeys(1, 5)) {
        await store.storePreKey(key.id, key);
      }
      await store.storeSignedPreKey(
        7,
        generateSignedPreKey(store.identityKeyPair, 7),
      );
      return store;
    }

    final left = MemoryVault();
    final bobPhone = await phone(bob.getName(), pushVault: left);

    /// [store] starts a session with Bob, as with what `GET /keys` gives.
    Future<void> startSession(E2eeStore store, {int? preKey}) async {
      final signed = await bobPhone.loadSignedPreKey(7);
      await SessionBuilder.fromSignalStore(store, bob).processPreKeyBundle(
        PreKeyBundle(
          bobPhone.registrationId,
          1,
          preKey,
          preKey == null
              ? null
              : (await bobPhone.loadPreKey(preKey)).getKeyPair().publicKey,
          7,
          signed.getKeyPair().publicKey,
          signed.signature,
          bobPhone.identityKeyPair.getPublicKey(),
        ),
      );
    }

    Future<CiphertextMessage> write(
      E2eeStore from,
      SignalProtocolAddress to,
      String text,
    ) => SessionCipher.fromStore(from, to).encrypt(utf8.encode(text));

    Future<String> read(
      E2eeStore store,
      SignalProtocolAddress sender,
      CiphertextMessage message,
    ) async {
      final cipher = SessionCipher.fromStore(store, sender);
      return utf8.decode(
        message is PreKeySignalMessage
            ? await cipher.decrypt(message)
            : await cipher.decryptFromSignal(message as SignalMessage),
      );
    }

    final messages = <Map<String, Object?>>[];
    final expected = <Map<String, String>>[];

    /// The extension gets [message] with the keys as they are now.
    Future<void> arrives(
      CiphertextMessage message, {
      String? says,
      String? fails,
      SignalProtocolAddress from = alice,
      Uint8List? content,
    }) async {
      await pumpEventQueue();
      messages.add({
        'keys': await left.read(),
        'type': message is PreKeySignalMessage ? 'prekey' : 'whisper',
        'content': base64Encode(content ?? message.serialize()),
        'sender': from.getName(),
        'device': from.getDeviceId(),
      });
      expected.add(says != null ? {'text': says} : {'error': fails!});
    }

    // Two first messages in a row, before the app is opened.
    var alicePhone = await phone(alice.getName());
    await startSession(alicePhone, preKey: 3);
    final first = await write(alicePhone, bob, 'Hello');
    final second = await write(alicePhone, bob, 'ආයුබෝවන් 👋');
    expect(first, isA<PreKeySignalMessage>());
    await arrives(first, says: 'Hello');
    await arrives(second, says: 'ආයුබෝවන් 👋');

    // The app has read the first, which used up the one-time key.
    expect(await read(bobPhone, alice, first), 'Hello');
    expect(await bobPhone.containsPreKey(3), isFalse);
    await arrives(second, says: 'ආයුබෝවන් 👋');
    await arrives(first, fails: 'alreadyRead');

    // After an answer, on new keys, some of them skipped.
    await read(alicePhone, bob, await write(bobPhone, alice, 'Hi'));
    final more = [
      for (var i = 0; i < 4; i++) await write(alicePhone, bob, 'More $i'),
    ];
    expect(more.first, isA<SignalMessage>());
    await arrives(more[0], says: 'More 0');
    await arrives(more[3], says: 'More 3');
    await arrives(second, says: 'ආයුබෝවන් 👋');
    expect(await read(bobPhone, alice, more[2]), 'More 2');
    await arrives(more[0], says: 'More 0');
    await arrives(more[2], fails: 'alreadyRead');
    await arrives(more[3], says: 'More 3');

    // Back and forth a few times.
    for (var i = 0; i < 3; i++) {
      await read(alicePhone, bob, await write(bobPhone, alice, 'Ping $i'));
      final pong = await write(alicePhone, bob, 'Pong $i');
      await arrives(pong, says: 'Pong $i');
      expect(await read(bobPhone, alice, pong), 'Pong $i');
    }

    // Alice reinstalls: new keys, no one-time key left for her. What she
    // wrote before still opens with the old session.
    await read(alicePhone, bob, await write(bobPhone, alice, 'Still there?'));
    final late = await write(alicePhone, bob, 'On my way');
    alicePhone = await phone(alice.getName());
    await startSession(alicePhone);
    final again = await write(alicePhone, bob, 'New phone');
    await arrives(again, says: 'New phone');
    expect(await read(bobPhone, alice, again), 'New phone');
    await arrives(late, says: 'On my way');

    // What can't be read says why, and shows nothing wrong.
    final next = await write(alicePhone, bob, 'x' * 5000);
    await arrives(next, says: 'x' * 5000);
    final changed = next.serialize();
    changed[changed.length - 20] ^= 1;
    await arrives(next, content: changed, fails: 'badMac');
    await arrives(next, content: Uint8List(3), fails: 'badMessage');
    const laptop = SignalProtocolAddress('+94770000001', 2);
    await arrives(more[3], from: laptop, fails: 'noSession');

    final answer = await run(messages: messages, keys: await left.read());
    final got = [
      for (final message in answer['messages'] as List) message as Map,
    ];
    expect(got, expected);
    expect(answer['vault'], await left.read());
    // It's only what reading takes: not the keys to the chat history.
    expect(
      (await left.read()).keys,
      unorderedEquals(['identity', 'preKeys', 'signedPreKeys', 'sessions']),
    );

    // The app reads on as if no one else had.
    expect(await read(bobPhone, alice, next), 'x' * 5000);
    expect(await read(bobPhone, alice, late), 'On my way');

    await bobPhone.wipe();
    expect(left.data, isEmpty);
  });

  test('says what the app would say', () async {
    if (!hasSwift) return markTestSkipped('No Swift compiler');
    final random = Random(7);
    const pieces = [
      'a', 'B', '1', ' ', ' ', '*', '*', '_', '_', '~', '`', '```', '\n', //
      '.', ',', '(', 'හෙලෝ', 'ක්‍ෂ', '👍', 'é', ' ', //
      'https://x.com/a_b_', 'www.x.com', 'http://',
    ];
    final texts = [
      'Hello', '*Hello*', '_a_ ~b~ `c`', '2 * 3 * 4', 'snake_case_name', //
      '*_bold italic_*', '```one\ntwo```', '```` x ````', '_https://x.com_', //
      '*හෙලෝ* ok', '*a\nb*', '**', '', '*', '`*a*`', '*a* *b*', '*a*b*',
      for (var i = 0; i < 4000; i++)
        [
          for (var n = random.nextInt(12); n >= 0; n--)
            pieces[random.nextInt(pieces.length)],
        ].join(),
    ];
    final payloads = <(Map<String, Object?>, String?)>[
      for (final type in [
        null, 'text', 'image', 'video', 'audio', 'voice', 'file', 'sticker', //
        'location', 'contact', 'poll',
      ])
        for (final text in [null, '', '  ', '*Look* at this'])
          ({'text': ?text}, type),
    ];
    const types = [null, 'text', 'image', 'video', 'audio', 'voice', 'file'];
    final answer = await run(
      texts: texts,
      viewOnceTypes: types,
      previews: [
        for (final (payload, type) in payloads)
          {'payload': jsonEncode(payload), 'type': type},
        {'payload': 'not json', 'type': 'text'},
        {
          'payload': jsonEncode(CallKey.create('call-1').toPayload()),
          'type': 'text',
        },
        {
          'payload': jsonEncode({'text': CallKey.text}),
          'type': 'text',
        },
      ],
    );
    final plain = answer['texts'] as List;
    for (var i = 0; i < texts.length; i++) {
      expect(plain[i], plainText(texts[i]), reason: jsonEncode(texts[i]));
    }
    expect(answer['previews'], [
      for (final (payload, type) in payloads)
        ChatWBeeChatRepository.previewOf(payload, type),
      null,
      CallKey.text,
      CallKey.text,
    ]);
    // A call's key comes without a sound.
    expect(answer['callKeys'], [
      for (final _ in payloads) false,
      false,
      true,
      true,
    ]);
    // View once says only what it is, as on Android.
    expect(answer['viewOnce'], [
      for (final type in types) ViewOnce.ofType(type).preview,
    ]);
  });
}
