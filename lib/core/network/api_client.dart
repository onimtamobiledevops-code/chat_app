import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// The ChatWBee API. Swagger UI: https://chatwbee.bcqr.lk/docs/
const chatWBeeApiBaseUrl = 'https://api.chatwbee.bcqr.lk/api';

/// A failed API call. [statusCode] is `null` when the server could not be
/// reached at all.
class ApiException implements Exception {
  final int? statusCode;
  final String message;

  /// The server's machine-readable reason, e.g. `account_pending`.
  final String? code;

  /// The whole error body, for fields such as `attemptsLeft`.
  final Map<String, dynamic> body;

  /// From the `Retry-After` header, on a `429`.
  final Duration? retryAfter;

  const ApiException(
    this.message, {
    this.statusCode,
    this.code,
    this.body = const {},
    this.retryAfter,
  });

  bool get isNetworkError => statusCode == null;

  /// The session token is missing, expired or revoked. A 401 for a wrong
  /// one-time PIN or recovery code is not: the session is fine.
  bool get isUnauthorized =>
      statusCode == 401 && !_wrongSecretCodes.contains(code);

  static const _wrongSecretCodes = {
    'one_time_pin_incorrect',
    'recovery_code_incorrect',
  };

  /// The account is pending, rejected or suspended.
  bool get isAccountRestricted =>
      statusCode == 403 && (code?.startsWith('account_') ?? false);

  /// This device must enter the one-time PIN, create its PIN or unlock.
  bool get isPinRequired =>
      statusCode == 403 &&
      const {
        'one_time_pin_required',
        'pin_setup_required',
        'pin_required',
      }.contains(code);

  /// Too many wrong PINs: the device is paused until [blockedUntil].
  bool get isPinBlocked =>
      statusCode == 429 && code == 'pin_temporarily_blocked';

  /// This device is pending: link it from the primary first.
  bool get isDeviceLinkRequired =>
      statusCode == 403 && code == 'device_link_required';

  /// [isUnauthorized], [isAccountRestricted], [isPinRequired],
  /// [isPinBlocked] or [isDeviceLinkRequired]: the app must change screen.
  bool get changesAuthState =>
      isUnauthorized ||
      isAccountRestricted ||
      isPinRequired ||
      isPinBlocked ||
      isDeviceLinkRequired;

  /// On a `429`, when the server takes the request again, e.g. when an
  /// [isPinBlocked] pause ends.
  DateTime? get blockedUntil {
    final until = DateTime.tryParse(body['blockedUntil'] as String? ?? '');
    if (until != null) return until.toLocal();
    final seconds = (body['retryAfterSeconds'] as num?)?.toInt();
    final wait = seconds != null ? Duration(seconds: seconds) : retryAfter;
    return wait == null ? null : DateTime.now().add(wait);
  }

  /// Tries left, e.g. after a wrong one-time PIN or verification code.
  int? get attemptsLeft => (body['attemptsLeft'] as num?)?.toInt();

  @override
  String toString() => message;
}

/// What a 5xx says: the server's trouble, to try again later.
const serverTroubleMessage =
    'ChatWBee is having trouble right now. Please try again in a little '
    'while.';

/// A phone number (or other id) as one URL path segment: `+` becomes `%2B`.
String pathSegment(String value) => Uri.encodeComponent(value);

/// Sends JSON requests to the ChatWBee API with this device's session token.
class ApiClient {
  ApiClient({http.Client? httpClient, this.baseUrl = chatWBeeApiBaseUrl})
    : _http = httpClient ?? http.Client();

  final http.Client _http;
  final String baseUrl;

  static const _timeout = Duration(seconds: 30);

  /// Attachments are up to 25 MB.
  static const _downloadTimeout = Duration(minutes: 3);

  /// The session token from `POST /auth/verify`, sent as a Bearer token.
  String? token;

  final _authErrors = StreamController<ApiException>.broadcast();

  /// Errors from authenticated requests that change the app's screen
  /// ([ApiException.changesAuthState]): back to sign-in, the approval
  /// screen, a PIN screen or the link screen, from anywhere.
  Stream<ApiException> get authErrors => _authErrors.stream;

  final _reached = StreamController<bool>.broadcast();

  /// After each request: whether the server answered at all (`true`, even
  /// with an error), or not (`false`: no network, or no answer in time).
  /// For the "Trying to reconnect…" notice (MOBILE_INTEGRATION §15).
  Stream<bool> get reached => _reached.stream;

  /// Answers that came with another request's: see [expect].
  final _expected = <String, Map<String, dynamic>>{};

  /// The next [get] of [path] takes [answer] instead of asking: another
  /// request brought it along, e.g. unlocking brings the chats.
  void expect(String path, Map<String, dynamic> answer) =>
      _expected[path] = answer;

  /// Locked or signed out: what came before isn't for who comes next.
  void forgetExpected() => _expected.clear();

  Future<Map<String, dynamic>> get(
    String path, {
    bool authenticated = true,
  }) async =>
      _expected.remove(path) ??
      await _send('GET', path, authenticated: authenticated);

  Future<Map<String, dynamic>> post(
    String path, {
    Object? body,
    bool authenticated = true,
  }) => _send('POST', path, body: body, authenticated: authenticated);

  Future<Map<String, dynamic>> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);

  Future<Map<String, dynamic>> patch(String path, {Object? body}) =>
      _send('PATCH', path, body: body);

  Future<Map<String, dynamic>> delete(String path) => _send('DELETE', path);

  /// Downloads a file, e.g. an encrypted attachment. [url] may be relative
  /// to the server. The session token is only sent to the API's own host.
  Future<Uint8List> download(String url) async {
    final uri = Uri.parse(baseUrl).resolve(url);
    final request = http.Request('GET', uri);
    final token = this.token;
    if (token != null && uri.host == Uri.parse(baseUrl).host) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    try {
      final response = await http.Response.fromStream(
        await _http.send(request).timeout(_downloadTimeout),
      ).timeout(_downloadTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response.bodyBytes;
      }
      throw ApiException(
        "The file couldn't be downloaded (${response.statusCode}).",
        statusCode: response.statusCode,
      );
    } on TimeoutException {
      throw const ApiException('The download is taking too long.');
    } on http.ClientException {
      throw const ApiException(
        "Can't reach ChatWBee. Check your internet connection.",
      );
    }
  }

  /// Uploads [files] as `multipart/form-data`.
  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required List<http.MultipartFile> files,
    Map<String, String> fields = const {},
  }) {
    final request = http.MultipartRequest('POST', _uri(path))
      ..fields.addAll(fields)
      ..files.addAll(files);
    return _run(request, authenticated: true, timeout: _downloadTimeout);
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Object? body,
    bool authenticated = true,
  }) {
    final request = http.Request(method, _uri(path));
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    return _run(request, authenticated: authenticated);
  }

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<Map<String, dynamic>> _run(
    http.BaseRequest request, {
    required bool authenticated,
    Duration timeout = _timeout,
  }) async {
    request.headers['Accept'] = 'application/json';
    final token = this.token;
    if (authenticated && token != null) {
      request.headers['Authorization'] = 'Bearer $token';
    }

    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _http.send(request).timeout(timeout),
      ).timeout(timeout);
    } on TimeoutException {
      _reached.add(false);
      throw const ApiException(
        'ChatWBee is taking too long to respond. Please try again.',
      );
    } on http.ClientException {
      _reached.add(false);
      throw const ApiException(
        "Can't reach ChatWBee. Check your internet connection.",
      );
    }
    _reached.add(true);

    final json = _decode(response.body);
    final ok =
        response.statusCode >= 200 &&
        response.statusCode < 300 &&
        json['success'] != false;
    if (ok) return json;

    final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
    // The server's own trouble (MOBILE_INTEGRATION §15): its words are for
    // its log, not for people. Sends are safe to try again later.
    final serverTrouble = response.statusCode >= 500;
    final error = ApiException(
      serverTrouble
          ? serverTroubleMessage
          : json['error'] as String? ??
                'Something went wrong (${response.statusCode}). '
                    'Please try again.',
      statusCode: response.statusCode,
      code: json['code'] as String?,
      body: json,
      retryAfter: retryAfter == null ? null : Duration(seconds: retryAfter),
    );
    if (authenticated && token != null && error.changesAuthState) {
      _authErrors.add(error);
    }
    throw error;
  }

  static Map<String, dynamic> _decode(String body) {
    if (body.isEmpty) return const {};
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } on FormatException {
      return const {};
    }
  }
}

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());
