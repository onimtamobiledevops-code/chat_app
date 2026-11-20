import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// The ChatWBee API. Swagger UI: https://chatwbee.bcqr.lk/docs/
const chatWBeeApiBaseUrl = 'https://chatwbee.bcqr.lk/api';

/// A failed API call. [statusCode] is `null` when the server could not be
/// reached at all.
class ApiException implements Exception {
  final int? statusCode;
  final String message;

  /// The server's machine-readable reason, e.g. `account_pending`.
  final String? code;

  const ApiException(this.message, {this.statusCode, this.code});

  bool get isNetworkError => statusCode == null;

  /// The session token is missing, expired or revoked.
  bool get isUnauthorized => statusCode == 401;

  /// The account is pending, rejected or suspended.
  bool get isAccountRestricted =>
      statusCode == 403 && (code?.startsWith('account_') ?? false);

  @override
  String toString() => message;
}

/// Sends JSON requests to the ChatWBee API with this device's session token.
class ApiClient {
  ApiClient({http.Client? httpClient, this.baseUrl = chatWBeeApiBaseUrl})
    : _http = httpClient ?? http.Client();

  final http.Client _http;
  final String baseUrl;

  static const _timeout = Duration(seconds: 30);

  /// The session token from `POST /auth/verify`, sent as a Bearer token.
  String? token;

  final _authErrors = StreamController<ApiException>.broadcast();

  /// 401s and account-status 403s from authenticated requests, so the app
  /// can return to sign-in or the approval screen from anywhere.
  Stream<ApiException> get authErrors => _authErrors.stream;

  Future<Map<String, dynamic>> get(String path) => _send('GET', path);

  Future<Map<String, dynamic>> post(
    String path, {
    Object? body,
    bool authenticated = true,
  }) => _send('POST', path, body: body, authenticated: authenticated);

  Future<Map<String, dynamic>> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);

  Future<Map<String, dynamic>> delete(String path) => _send('DELETE', path);

  /// Uploads [files] as `multipart/form-data`.
  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required List<http.MultipartFile> files,
    Map<String, String> fields = const {},
  }) {
    final request = http.MultipartRequest('POST', _uri(path))
      ..fields.addAll(fields)
      ..files.addAll(files);
    return _run(request, authenticated: true);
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
  }) async {
    request.headers['Accept'] = 'application/json';
    final token = this.token;
    if (authenticated && token != null) {
      request.headers['Authorization'] = 'Bearer $token';
    }

    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _http.send(request).timeout(_timeout),
      ).timeout(_timeout);
    } on TimeoutException {
      throw const ApiException(
        'ChatWBee is taking too long to respond. Please try again.',
      );
    } on http.ClientException {
      throw const ApiException(
        "Can't reach ChatWBee. Check your internet connection.",
      );
    }

    final json = _decode(response.body);
    final ok =
        response.statusCode >= 200 &&
        response.statusCode < 300 &&
        json['success'] != false;
    if (ok) return json;

    final error = ApiException(
      json['error'] as String? ??
          'Something went wrong (${response.statusCode}). Please try again.',
      statusCode: response.statusCode,
      code: json['code'] as String?,
    );
    if (authenticated &&
        token != null &&
        (error.isUnauthorized || error.isAccountRestricted)) {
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
