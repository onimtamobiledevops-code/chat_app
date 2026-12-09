import 'dart:convert';
import 'dart:typed_data';

import 'package:chat_app/core/network/api_client.dart';
import 'package:chat_app/core/utils/photo.dart';
import 'package:chat_app/data/repositories/profile_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// [head], then some bytes.
Uint8List _file(List<int> head) =>
    Uint8List.fromList([...head, ...List.filled(32, 0)]);

void main() {
  group('photos: JPEG, PNG, GIF or WebP, up to 5 MB', () {
    final jpeg = _file([0xFF, 0xD8, 0xFF, 0xE0]);
    final png = _file([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    // An iPhone photo: an ISO box, `ftypheic`.
    final heic = _file([0, 0, 0, 0x18, ...'ftypheic'.codeUnits]);

    test('the type is read from the photo itself', () {
      expect(photoTypeOf(jpeg), 'jpeg');
      expect(photoTypeOf(png), 'png');
      expect(photoTypeOf(_file('GIF89a'.codeUnits)), 'gif');
      expect(
        photoTypeOf(
          _file([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits]),
        ),
        'webp',
      );
      expect(photoTypeOf(heic), isNull);
      expect(photoTypeOf(_file('RIFF'.codeUnits)), isNull); // A WAV, say.
      expect(photoTypeOf(Uint8List(2)), isNull);
    });

    test('a PNG named .jpg goes as a PNG; a HEIC or a bigger photo is '
        'turned down here', () async {
      final requests = <String>[];
      final profiles = ProfileRepository(
        ApiClient(
          httpClient: MockClient((request) async {
            // The photo's bytes aren't UTF-8.
            requests.add(latin1.decode(request.bodyBytes));
            return http.Response(
              '{"success":true,"profileImageUrl":"https://x/a.png"}',
              200,
            );
          }),
        ),
      );

      await profiles.uploadAvatar(png, fileName: 'IMG_0001.jpg');
      expect(requests.single, contains('filename="avatar.png"'));
      expect(
        requests.single.toLowerCase(),
        contains('content-type: image/png'),
      );

      for (final (photo, why) in [
        (heic, 'Choose a JPEG, PNG, GIF or WebP photo.'),
        (
          Uint8List(maxPhotoBytes + 1)..setAll(0, jpeg),
          'Photos can be up to 5 MB.',
        ),
      ]) {
        await expectLater(
          profiles.uploadAvatar(photo, fileName: 'IMG_0002.jpg'),
          throwsA(isA<ApiException>().having((e) => e.message, 'message', why)),
        );
      }
      expect(requests, hasLength(1));
    });
  });
}
