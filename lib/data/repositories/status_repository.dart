import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../../core/network/api_client.dart';
import '../../core/utils/photo.dart';
import '../models/status_models.dart';

/// Statuses: 24-hour texts and photos (MOBILE_INTEGRATION §6). Not
/// end-to-end encrypted, so photos go up as they are.
class StatusRepository {
  StatusRepository(this._api);

  final ApiClient _api;

  /// Texts and captions are at most this long.
  static const maxText = 700;
  static const maxPhotoBytes = 10 * 1024 * 1024;

  /// A user can have this many live statuses.
  static const maxLive = 30;

  static const _tooMany = ApiException(
    'You can have up to $maxLive statuses at a time. Delete one or wait '
    'for one to end.',
    statusCode: 409,
  );

  Future<StatusFeed> fetch() async =>
      StatusFeed.fromJson(await _api.get('/statuses'));

  /// The new status, if the server sends it back.
  Future<StatusUpdate?> postText(
    String text, {
    int? background,
    String? fontStyle,
  }) async {
    Future<StatusUpdate?> post({required bool withFont}) => _post(
      () => _api.post(
        '/statuses',
        body: {
          'text': text,
          if (background != null) 'backgroundColor': hexColor(background),
          if (withFont && fontStyle != null) 'fontStyle': fontStyle,
        },
      ),
    );
    try {
      return await post(withFont: true);
    } on ApiException catch (e) {
      // `fontStyle` isn't in the API (MOBILE_INTEGRATION §6): a server that
      // doesn't take it may refuse it. Without it, the others see the
      // normal font.
      if (fontStyle == null || e.statusCode != 400) rethrow;
      return post(withFont: false);
    }
  }

  /// A JPEG, PNG, GIF or WebP photo of up to 10 MB.
  Future<StatusUpdate?> postPhoto(Uint8List bytes, {String? caption}) async {
    final type = checkStatusPhoto(bytes);
    return await _post(
      () => _api.postMultipart(
        '/statuses',
        files: [
          http.MultipartFile.fromBytes(
            'file',
            bytes,
            filename: photoFileName('status', type),
            contentType: MediaType('image', type),
          ),
        ],
        fields: {
          if (caption != null && caption.trim().isNotEmpty) 'caption': caption,
        },
      ),
    );
  }

  /// The photo's type, as [photoTypeOf] says, or why it can't be posted.
  static String checkStatusPhoto(Uint8List bytes) {
    if (bytes.length > maxPhotoBytes) {
      throw const ApiException('Photos for a status can be up to 10 MB.');
    }
    return photoTypeOf(bytes) ??
        (throw const ApiException('Choose a JPEG, PNG, GIF or WebP photo.'));
  }

  Future<StatusUpdate?> _post(
    Future<Map<String, dynamic>> Function() send,
  ) async {
    final Map<String, dynamic> body;
    try {
      body = await send();
    } on ApiException catch (e) {
      if (e.statusCode == 409) throw _tooMany;
      rethrow;
    }
    final status = body['status'];
    return status is Map
        ? StatusUpdate.fromJson(status.cast<String, dynamic>())
        : null;
  }

  /// A photo status's picture. It needs the session token.
  Future<Uint8List> photo(String statusId) =>
      _api.download('${_api.baseUrl}/statuses/${pathSegment(statusId)}/image');

  Future<void> markViewed(String statusId) =>
      _api.post('/statuses/${pathSegment(statusId)}/view');

  /// Who has seen one of the user's statuses, and how many.
  Future<({List<StatusViewer> viewers, int count})> viewers(
    String statusId,
  ) async {
    final body = await _api.get('/statuses/${pathSegment(statusId)}/viewers');
    final list = body['viewers'];
    final viewers = [
      for (final viewer in list is List ? list : const [])
        if (viewer is Map)
          StatusViewer.fromJson(viewer.cast<String, dynamic>()),
    ];
    return (
      viewers: viewers,
      count: (body['count'] as num?)?.toInt() ?? viewers.length,
    );
  }

  Future<void> delete(String statusId) =>
      _api.delete('/statuses/${pathSegment(statusId)}');
}

final statusRepositoryProvider = Provider<StatusRepository>(
  (ref) => StatusRepository(ref.watch(apiClientProvider)),
);
