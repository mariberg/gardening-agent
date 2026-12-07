import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../auth/auth_service.dart';

/// A structured API error returned by the backend, or synthesised for
/// network-level failures.
///
/// Carries the machine-readable [error] code, a human-readable [message], and
/// the backend-assigned [requestId] for tracing.
class ApiError {
  final String error;
  final String message;
  final String requestId;

  const ApiError({
    required this.error,
    required this.message,
    required this.requestId,
  });

  factory ApiError.fromJson(Map<String, dynamic> json) => ApiError(
        error: json['error'] as String? ?? 'unknown_error',
        message: json['message'] as String? ?? 'Unknown error',
        requestId: json['request_id'] as String? ?? '',
      );

  /// Creates a synthetic [ApiError] for client-side error conditions that do
  /// not correspond to a real backend response (e.g. timeout, network error).
  static ApiError synthetic(String code, String msg) =>
      ApiError(error: code, message: msg, requestId: '');
}

/// Thrown when [ApiClient] encounters an unrecoverable HTTP error.
class ApiException implements Exception {
  final int statusCode;
  final ApiError apiError;

  const ApiException(this.statusCode, this.apiError);

  /// Convenience factory for internal synthetic errors.
  factory ApiException.synthetic(int statusCode, String code, String msg) =>
      ApiException(statusCode, ApiError.synthetic(code, msg));

  /// Human-readable error message delegated to [apiError].
  String get message => apiError.message;

  @override
  String toString() =>
      'ApiException($statusCode, ${apiError.error}): ${apiError.message}';
}

/// HTTP client that injects Cognito ID tokens into backend requests and
/// handles HTTP 401 responses with a single token-refresh retry.
///
/// Requirements 5.1–5.6.
class ApiClient {
  final AuthService _authService;
  final String _baseUrl;
  final http.Client _httpClient;

  ApiClient({
    required AuthService authService,
    required String baseUrl,
    http.Client? httpClient,
  })  : _authService = authService,
        _baseUrl = baseUrl,
        _httpClient = httpClient ?? http.Client();

  /// Returns `true` when [url] targets the configured backend base URL.
  ///
  /// Authorization headers are only attached for backend URLs (Requirement 5.6).
  bool _isBackendUrl(String url) => url.startsWith(_baseUrl);

  /// Sends an HTTP GET request to [path] (appended to [_baseUrl]).
  Future<http.Response> get(String path, {Map<String, String>? headers}) =>
      _send('GET', path, headers: headers);

  /// Sends an HTTP POST request to [path] (appended to [_baseUrl]).
  Future<http.Response> post(
    String path, {
    Object? body,
    Map<String, String>? headers,
  }) =>
      _send('POST', path, body: body, headers: headers);

  /// Sends an HTTP PATCH request to [path] (appended to [_baseUrl]).
  ///
  /// Requirement 1.4: PATCH support for partial updates.
  Future<http.Response> patch(
    String path, {
    Object? body,
    Map<String, String>? headers,
  }) =>
      _send('PATCH', path, body: body, headers: headers);

  /// Sends an HTTP DELETE request to [path] (appended to [_baseUrl]).
  Future<http.Response> delete(
    String path, {
    Map<String, String>? headers,
  }) =>
      _send('DELETE', path, headers: headers);

  /// PUTs raw bytes directly to an arbitrary [url] without injecting an
  /// Authorization header. Used exclusively for S3 presigned uploads.
  ///
  /// Requirement 2.6: no auth header on non-backend URLs.
  Future<http.Response> putRaw(
    String url,
    List<int> bytes,
    String contentType,
  ) async {
    final request = http.Request('PUT', Uri.parse(url))
      ..headers['Content-Type'] = contentType
      ..bodyBytes = bytes;
    final streamed = await _httpClient
        .send(request)
        .timeout(const Duration(seconds: 30));
    return http.Response.fromStream(streamed);
  }

  /// Builds and sends an HTTP request, attaching Authorization header for
  /// backend URLs and retrying once on HTTP 401 (Requirement 5.3).
  Future<http.Response> _send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? headers,
  }) async {
    // Requirement 1.3: ensure exactly one `/` separates the base URL and the
    // relative path, regardless of whether the base has a trailing slash or
    // the path has a leading slash.
    final base = _baseUrl.endsWith('/') ? _baseUrl.substring(0, _baseUrl.length - 1) : _baseUrl;
    final segment = path.startsWith('/') ? path : '/$path';
    final url = '$base$segment';
    final allHeaders = Map<String, String>.from(headers ?? {});

    if (_isBackendUrl(url)) {
      // Requirement 5.1: attach ID token (see AuthService.getValidIdToken) before dispatching the request.
      final token = await _authService.getValidIdToken();
      allHeaders['Authorization'] = 'Bearer $token';
    }

    final response = await _executeRequest(method, url, allHeaders, body);

    // Requirement 2.4: handle 401 with token-refresh retry before error parsing.
    if (response.statusCode == 401 && _isBackendUrl(url)) {
      try {
        final newToken = await _authService.getValidIdToken();
        allHeaders['Authorization'] = 'Bearer $newToken';
        final retryResponse =
            await _executeRequest(method, url, allHeaders, body);

        if (retryResponse.statusCode == 401) {
          // Requirement 5.5: retry also returned 401 — session is invalid.
          await _authService.signOut();
          throw ApiException.synthetic(
              401, 'auth_failed', 'Authentication failed after token refresh');
        }

        // Parse errors on the retry response (non-401 errors).
        _checkResponse(retryResponse);
        return retryResponse;
      } on AuthException {
        // Requirement 5.4: token refresh itself failed.
        throw ApiException.synthetic(401, 'auth_failed', 'Token refresh failed');
      }
    }

    // Requirements 3.1–3.4: parse 4xx/5xx into ApiException.
    _checkResponse(response);
    return response;
  }

  /// Throws an [ApiException] for any 4xx or 5xx response.
  ///
  /// Attempts to parse the body as an [ApiError]; falls back to a synthetic
  /// [ApiError] when the body is not valid JSON or is missing required fields.
  ///
  /// Requirements 3.1, 3.2, 3.3, 3.4.
  void _checkResponse(http.Response response) {
    if (response.statusCode >= 400) {
      ApiError apiError;
      try {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        apiError = ApiError.fromJson(json);
      } catch (_) {
        apiError = ApiError.synthetic(
            'parse_error', 'Unexpected response format');
      }
      throw ApiException(response.statusCode, apiError);
    }
  }

  /// Constructs and sends an [http.Request], returning the resolved response.
  ///
  /// Applies a 30-second timeout (Requirement 3.6) and translates network-level
  /// failures into [ApiException] (Requirements 3.5, 3.7).
  Future<http.Response> _executeRequest(
    String method,
    String url,
    Map<String, String> headers,
    Object? body,
  ) async {
    final request = http.Request(method, Uri.parse(url))
      ..headers.addAll(headers);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      final streamed = await _httpClient
          .send(request)
          .timeout(const Duration(seconds: 30));
      return http.Response.fromStream(streamed);
    } on TimeoutException {
      throw ApiException.synthetic(0, 'timeout', 'timeout');
    } on SocketException {
      throw ApiException.synthetic(0, 'network_error', 'network_error');
    } on http.ClientException {
      throw ApiException.synthetic(0, 'network_error', 'network_error');
    }
  }
}
