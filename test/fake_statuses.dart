import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The server's `/statuses` endpoints (MOBILE_INTEGRATION §6), keeping
/// what's posted, seen and deleted. Every other request just succeeds.
class FakeStatusServer {
  FakeStatusServer({List<Map<String, Object?>>? mine, this.people = const []})
    : mine = mine ?? [];

  final List<Map<String, Object?>> mine;

  /// `contacts`: each person with their `statuses`.
  final List<Map<String, Object?>> people;

  /// Each status request, e.g. `POST /statuses/k1/view`.
  final requests = <String>[];

  /// The bodies of `POST /statuses`: JSON, or a multipart's text.
  final posted = <String>[];

  /// Who has seen each of the user's statuses.
  final viewers = <String, List<Map<String, Object?>>>{};

  /// Statuses that answer `404`: expired, deleted, or out of sight.
  final gone = <String>{};

  /// Like a server that refuses `font` and `background`, which its API
  /// spec doesn't list yet.
  var rejectStyle = false;

  /// What `GET /statuses/{id}/image` sends, and the headers it was asked
  /// with.
  Uint8List photo = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
  final photoHeaders = <Map<String, String>>[];

  var _next = 0;

  static Map<String, Object?> text(
    String id,
    String text, {
    String userId = 'me',
    Duration ago = const Duration(hours: 1),
    Duration? left,
    bool viewed = false,
    int viewCount = 0,
    String? backgroundColor,
    String? background,
    String? font,
  }) {
    final created = clock.now().subtract(ago);
    return {
      'statusId': id,
      'userId': userId,
      'type': 'text',
      'text': text,
      'backgroundColor': ?backgroundColor,
      'background': ?background,
      'font': ?font,
      'createdAt': created.toUtc().toIso8601String(),
      'expiresAt':
          (left == null
                  ? created.add(const Duration(hours: 24))
                  : clock.now().add(left))
              .toUtc()
              .toIso8601String(),
      'viewed': viewed,
      'viewCount': viewCount,
    };
  }

  static Map<String, Object?> person(
    String userId,
    String name,
    List<Map<String, Object?>> statuses,
  ) => {
    'userId': userId,
    'name': name,
    'profileImageUrl': null,
    'hasUnviewed': statuses.any((s) => s['viewed'] != true),
    'latestAt': statuses.last['createdAt'],
    'statuses': statuses,
  };

  http.Client get client => MockClient((request) async {
    final path = request.url.path.replaceFirst(RegExp('^/api'), '');
    if (!path.startsWith('/statuses')) return _ok({});
    requests.add('${request.method} $path');
    final segments = path.split('/').skip(2).toList(); // after "statuses"
    final statusId = segments.firstOrNull;
    if (statusId != null && gone.contains(statusId)) {
      return _json({'success': false, 'error': 'Status not found'}, 404);
    }

    switch ((request.method, segments)) {
      case ('GET', []):
        return _ok({'mine': mine, 'contacts': people});
      case ('POST', []):
        final type = request.headers['content-type'] ?? '';
        // A photo's bytes aren't UTF-8.
        posted.add(
          type.startsWith('multipart')
              ? latin1.decode(request.bodyBytes)
              : request.body,
        );
        final json = type.startsWith('multipart')
            ? const <String, Object?>{}
            : jsonDecode(request.body) as Map<String, dynamic>;
        if (rejectStyle &&
            (json.containsKey('font') || json.containsKey('background'))) {
          return _json({'success': false, 'error': 'Unknown font'}, 400);
        }
        final status = {
          'font': ?json['font'],
          'background': ?json['background'],
          'backgroundColor': ?json['backgroundColor'],
          ...text(
            'new-${_next++}',
            type.startsWith('multipart')
                ? 'photo'
                : jsonDecode(request.body)['text'] as String,
            ago: Duration.zero,
          ),
          if (type.startsWith('multipart')) 'type': 'image',
        };
        mine.add(status);
        return _json({'success': true, 'status': status}, 201);
      case ('POST', [_, 'view']):
        for (final person in people) {
          for (final status in person['statuses'] as List) {
            if ((status as Map)['statusId'] == statusId) {
              status['viewed'] = true;
            }
          }
        }
        return _ok({});
      case ('GET', [_, 'viewers']):
        final seen = viewers[statusId] ?? const [];
        return _ok({'viewers': seen, 'count': seen.length});
      case ('GET', [_, 'image']):
        photoHeaders.add(request.headers);
        return http.Response.bytes(photo, 200);
      case ('DELETE', [_]):
        mine.removeWhere((status) => status['statusId'] == statusId);
        return _ok({});
    }
    return _json({'success': false}, 400);
  });

  static http.Response _ok(Map<String, Object?> body) =>
      _json({'success': true, ...body}, 200);

  static http.Response _json(Map<String, Object?> body, int status) =>
      http.Response(jsonEncode(body), status);
}
