/// Property-Based Test — Auth header always set on backend requests
///
/// **Property 2: Authorization header is always set on backend requests**
/// **Validates: Requirements 1.5, 2.1**
///
/// For any HTTP method (GET, POST, PATCH) and any backend-targeted path,
/// the request dispatched by [ApiClient] must include an
/// `Authorization: Bearer <token>` header where `<token>` is exactly the
/// value returned by [AuthService.getValidIdToken].
library;

import 'package:glados/glados.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:garden_app/network/api_client.dart';
import 'package:garden_app/auth/auth_service.dart';

// ---------------------------------------------------------------------------
// Controllable stub AuthService
// ---------------------------------------------------------------------------

/// An [AuthService] stub whose token value can be set per test run.
class _StubAuthService implements AuthService {
  final String token;

  const _StubAuthService(this.token);

  @override
  Future<String> getValidIdToken() async => token;

  @override
  Future<void> signOut() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ---------------------------------------------------------------------------
// Custom generators
// ---------------------------------------------------------------------------

extension _AuthHeaderGenerators on Any {
  /// Generates an arbitrary non-empty printable-ASCII token string.
  ///
  /// Uses printable ASCII letters/digits to stay within typical JWT character
  /// sets while still exercising a wide range of token values.
  Generator<String> get arbitraryToken =>
      any.nonEmptyLetterOrDigits;

  /// Generates a backend-style relative path like `/api/v1/plants` or
  /// `/api/v1/users/me`.
  ///
  /// Always starts with `/` so it is trivially a backend-targeted path.
  Generator<String> get backendPath =>
      any.nonEmptyLetterOrDigits.map((segment) => '/$segment');
}

// ---------------------------------------------------------------------------
// Enum-like value — which HTTP method to exercise
// ---------------------------------------------------------------------------

enum _Method { get, post, patch }

const _allMethods = _Method.values;

// ---------------------------------------------------------------------------
// Helper — dispatch a request via ApiClient and capture headers
// ---------------------------------------------------------------------------

const _baseUrl = 'https://backend.example.com';

/// Sends a [method] request for [path] using an [ApiClient] backed by a
/// capturing [MockClient]. Returns the headers of the single captured request.
Future<Map<String, String>> _captureHeaders({
  required String token,
  required String path,
  required _Method method,
}) async {
  Map<String, String>? capturedHeaders;

  final mock = MockClient((request) async {
    // Header names are case-insensitive; normalise so lookups are stable.
    capturedHeaders = {
      for (final e in request.headers.entries) e.key.toLowerCase(): e.value,
    };
    return http.Response('{}', 200);
  });

  final client = ApiClient(
    authService: _StubAuthService(token),
    baseUrl: _baseUrl,
    httpClient: mock,
  );

  switch (method) {
    case _Method.get:
      await client.get(path);
    case _Method.post:
      await client.post(path, body: const {});
    case _Method.patch:
      await client.patch(path, body: const {});
  }

  return capturedHeaders!;
}

// ---------------------------------------------------------------------------
// Property 2 — Authorization header is always set on backend requests
// ---------------------------------------------------------------------------

void main() {
  group('Property 2 — Authorization header is always set on backend requests',
      () {
    // -----------------------------------------------------------------------
    // Property test: for ANY token and ANY path, all three methods attach it
    // -----------------------------------------------------------------------

    Glados2<String, String>(
      any.arbitraryToken,
      any.backendPath,
    ).test(
      'GET to backend path always carries Authorization: Bearer <token>',
      (token, path) async {
        final headers = await _captureHeaders(
          token: token,
          path: path,
          method: _Method.get,
        );

        expect(
          headers['authorization'],
          equals('Bearer $token'),
          reason:
              'GET $path with token="$token" — '
              'expected Authorization: Bearer $token but got: '
              '${headers['authorization']}',
        );
      },
    );

    Glados2<String, String>(
      any.arbitraryToken,
      any.backendPath,
    ).test(
      'POST to backend path always carries Authorization: Bearer <token>',
      (token, path) async {
        final headers = await _captureHeaders(
          token: token,
          path: path,
          method: _Method.post,
        );

        expect(
          headers['authorization'],
          equals('Bearer $token'),
          reason:
              'POST $path with token="$token" — '
              'expected Authorization: Bearer $token but got: '
              '${headers['authorization']}',
        );
      },
    );

    Glados2<String, String>(
      any.arbitraryToken,
      any.backendPath,
    ).test(
      'PATCH to backend path always carries Authorization: Bearer <token>',
      (token, path) async {
        final headers = await _captureHeaders(
          token: token,
          path: path,
          method: _Method.patch,
        );

        expect(
          headers['authorization'],
          equals('Bearer $token'),
          reason:
              'PATCH $path with token="$token" — '
              'expected Authorization: Bearer $token but got: '
              '${headers['authorization']}',
        );
      },
    );

    // -----------------------------------------------------------------------
    // Spot-checks — one for each method, concrete token and path values
    // -----------------------------------------------------------------------

    test(
      'GET /api/v1/plants attaches the exact token returned by AuthService',
      () async {
        const token = 'eyJhbGciOiJSUzI1NiJ9.test.signature';
        final headers = await _captureHeaders(
          token: token,
          path: '/api/v1/plants',
          method: _Method.get,
        );
        expect(headers['authorization'], equals('Bearer $token'));
      },
    );

    test(
      'POST /api/v1/plants/:id/action-logs attaches the exact token',
      () async {
        const token = 'access_token_abc123';
        final headers = await _captureHeaders(
          token: token,
          path: '/api/v1/plants/plant-001/action-logs',
          method: _Method.post,
        );
        expect(headers['authorization'], equals('Bearer $token'));
      },
    );

    test(
      'PATCH /api/v1/action-logs/:id attaches the exact token',
      () async {
        const token = 'refreshed_token_xyz';
        final headers = await _captureHeaders(
          token: token,
          path: '/api/v1/action-logs/log-001',
          method: _Method.patch,
        );
        expect(headers['authorization'], equals('Bearer $token'));
      },
    );

    test(
      'header value changes when AuthService returns a different token',
      () async {
        final headersA = await _captureHeaders(
          token: 'tokenA',
          path: '/api/v1/users/me',
          method: _Method.get,
        );
        final headersB = await _captureHeaders(
          token: 'tokenB',
          path: '/api/v1/users/me',
          method: _Method.get,
        );

        expect(headersA['authorization'], equals('Bearer tokenA'));
        expect(headersB['authorization'], equals('Bearer tokenB'));
        expect(
          headersA['authorization'],
          isNot(equals(headersB['authorization'])),
          reason: 'Different tokens must produce different Authorization headers',
        );
      },
    );
  });
}
