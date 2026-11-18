/// Property-Based Tests — ApiClient URL and auth header properties
///
/// **Property 1: URL construction never double-slashes**
/// **Validates: Requirements 1.3**
///
/// **Property 2: Authorization header is always set on backend requests**
/// **Validates: Requirements 1.5, 2.1**
library;

import 'package:glados/glados.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:garden_app/network/api_client.dart';
import 'package:garden_app/auth/auth_service.dart';

// ---------------------------------------------------------------------------
// Stub auth service (fixed token — used by Property 1)
// ---------------------------------------------------------------------------

class _StubAuthService implements AuthService {
  @override
  Future<String> getValidAccessToken() async => 'stub-token';

  @override
  Future<void> signOut() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ---------------------------------------------------------------------------
// Configurable-token stub (used by Property 2)
// ---------------------------------------------------------------------------

/// An [AuthService] stub that always returns [token] from
/// [getValidAccessToken]. Allows property tests to drive arbitrary token
/// values and verify they appear verbatim in the `Authorization` header.
class _TokenAuthService implements AuthService {
  final String token;
  _TokenAuthService(this.token);

  @override
  Future<String> getValidAccessToken() async => token;

  @override
  Future<void> signOut() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ---------------------------------------------------------------------------
// Custom generators
// ---------------------------------------------------------------------------

/// Generates a scheme + host fragment: `https://example.com` style strings.
/// The host is a non-empty lowercase alpha string.
extension UrlBaseAny on Any {
  /// Generates a base URL that always starts with `https://`, uses a
  /// non-empty hostname, and optionally ends with a trailing `/`.
  ///
  /// Produces inputs like:
  ///   - `https://api`
  ///   - `https://myhost/`
  ///   - `https://abc/some/prefix`
  ///   - `https://abc/some/prefix/`
  Generator<String> get baseUrl => any.combine2(
        // Non-empty hostname (letters only for simplicity/validity)
        any.nonEmptyLowercaseLetters,
        // Optional trailing slash: true = add `/`
        any.bool,
        (String host, bool trailingSlash) =>
            'https://$host${trailingSlash ? '/' : ''}',
      );

  /// Generates a relative API path, optionally prefixed with `/`.
  ///
  /// Produces inputs like:
  ///   - `api/v1/plants`
  ///   - `/api/v1/plants`
  ///   - `foo`
  ///   - `/foo`
  Generator<String> get relPath => any.combine2(
        // Non-empty alphanumeric path segment(s)
        any.nonEmptyLetterOrDigits,
        // Optional leading slash: true = prefix with `/`
        any.bool,
        (String segment, bool leadingSlash) =>
            '${leadingSlash ? '/' : ''}$segment',
      );

  /// Generates an arbitrary non-empty token string (letters + digits only,
  /// to keep values unambiguous in header assertions).
  Generator<String> get authToken => any.nonEmptyLetterOrDigits;

  /// Picks one of the three HTTP methods [ApiClient] exposes for backend
  /// requests: GET, POST, or PATCH.
  Generator<String> get backendMethod =>
      any.choose(const ['GET', 'POST', 'PATCH']);
}

// ---------------------------------------------------------------------------
// Helper — extract the URL that ApiClient actually dispatched
// ---------------------------------------------------------------------------

/// Builds an [ApiClient] backed by a capturing [MockClient] that always
/// returns HTTP 200 `{}`. Returns the URL of the single request dispatched
/// when [path] is used with [ApiClient.get].
Future<String> _captureUrl({
  required String baseUrl,
  required String path,
}) async {
  String? capturedUrl;

  final mock = MockClient((request) async {
    capturedUrl = request.url.toString();
    return http.Response('{}', 200);
  });

  final client = ApiClient(
    authService: _StubAuthService(),
    baseUrl: baseUrl,
    httpClient: mock,
  );

  await client.get(path);

  return capturedUrl!;
}

// ---------------------------------------------------------------------------
// Property 1 — no double-slashes except after the scheme
// ---------------------------------------------------------------------------

/// Returns `true` when [url] contains `//` in any position OTHER than the
/// scheme separator (`://`).
///
/// Strategy: strip the scheme prefix (everything up to and including `://`),
/// then check the remainder for `//`.
bool _hasSpuriousDoubleSlash(String url) {
  final schemeEnd = url.indexOf('://');
  if (schemeEnd == -1) {
    // No scheme at all — just check the whole string.
    return url.contains('//');
  }
  // Skip past `://` (3 chars) to get the authority + path.
  final afterScheme = url.substring(schemeEnd + 3);
  return afterScheme.contains('//');
}

void main() {
  group('Property 1 — URL construction never double-slashes', () {
    Glados2<String, String>(
      any.baseUrl,
      any.relPath,
    ).test(
      'constructed URL has no // after the scheme for any base URL / path combo',
      (baseUrl, path) async {
        final url = await _captureUrl(baseUrl: baseUrl, path: path);

        expect(
          _hasSpuriousDoubleSlash(url),
          isFalse,
          reason:
              'URL "$url" (from base="$baseUrl", path="$path") '
              'contains consecutive // outside the scheme separator.',
        );
      },
    );

    // ------------------------------------------------------------------
    // Concrete spot-checks that illustrate the four combinations
    // ------------------------------------------------------------------

    test(
      'base with trailing slash + path with leading slash → no double slash',
      () async {
        const base = 'https://api.example.com/';
        const path = '/api/v1/plants';
        final url = await _captureUrl(baseUrl: base, path: path);
        expect(_hasSpuriousDoubleSlash(url), isFalse,
            reason: 'Got: $url');
      },
    );

    test(
      'base without trailing slash + path without leading slash → no double slash',
      () async {
        const base = 'https://api.example.com';
        const path = 'api/v1/plants';
        final url = await _captureUrl(baseUrl: base, path: path);
        expect(_hasSpuriousDoubleSlash(url), isFalse,
            reason: 'Got: $url');
      },
    );

    test(
      'base with trailing slash + path without leading slash → no double slash',
      () async {
        const base = 'https://api.example.com/';
        const path = 'api/v1/plants';
        final url = await _captureUrl(baseUrl: base, path: path);
        expect(_hasSpuriousDoubleSlash(url), isFalse,
            reason: 'Got: $url');
      },
    );

    test(
      'base without trailing slash + path with leading slash → no double slash',
      () async {
        const base = 'https://api.example.com';
        const path = '/api/v1/plants';
        final url = await _captureUrl(baseUrl: base, path: path);
        expect(_hasSpuriousDoubleSlash(url), isFalse,
            reason: 'Got: $url');
      },
    );
  });

  // -------------------------------------------------------------------------
  // Property 2 — Authorization header is always set on backend requests
  // -------------------------------------------------------------------------

  group('Property 2 — Authorization header is always set on backend requests', () {
    /// Sends a request via [ApiClient] using the given [method] and [path],
    /// backed by a [MockClient] that captures the request and returns HTTP 200.
    /// Returns the captured request so assertions can inspect its headers.
    Future<http.Request> captureRequest({
      required String token,
      required String baseUrl,
      required String method,
      required String path,
    }) async {
      http.Request? captured;

      final mock = MockClient((request) async {
        captured = request;
        return http.Response('{}', 200);
      });

      final client = ApiClient(
        authService: _TokenAuthService(token),
        baseUrl: baseUrl,
        httpClient: mock,
      );

      switch (method) {
        case 'GET':
          await client.get(path);
          break;
        case 'POST':
          await client.post(path, body: <String, dynamic>{});
          break;
        case 'PATCH':
          await client.patch(path, body: <String, dynamic>{});
          break;
        default:
          throw ArgumentError('Unexpected method: $method');
      }

      return captured!;
    }

    Glados3<String, String, String>(
      any.authToken,
      any.relPath,
      any.backendMethod,
    ).test(
      'outgoing request always carries Authorization: Bearer <token> '
      'for any token, path, and HTTP method (GET/POST/PATCH)',
      (token, path, method) async {
        // Use the token itself as part of the base URL host to guarantee
        // the URL is a backend URL regardless of the generated token value.
        // The base URL is distinct from any external origin.
        const baseUrl = 'https://api.example.com';

        final request = await captureRequest(
          token: token,
          baseUrl: baseUrl,
          method: method,
          path: path,
        );

        final authHeader = request.headers['Authorization'] ??
            request.headers['authorization'];

        expect(
          authHeader,
          equals('Bearer $token'),
          reason:
              'Method=$method path="$path" token="$token": '
              'expected Authorization header "Bearer $token" '
              'but got "${authHeader ?? '<absent>'}".',
        );
      },
    );

    // ------------------------------------------------------------------
    // Concrete spot-checks for each HTTP method
    // ------------------------------------------------------------------

    test('GET request carries Authorization: Bearer header', () async {
      const token = 'my-access-token-get';
      final request = await captureRequest(
        token: token,
        baseUrl: 'https://api.example.com',
        method: 'GET',
        path: '/api/v1/plants',
      );
      expect(
        request.headers['Authorization'],
        equals('Bearer $token'),
      );
    });

    test('POST request carries Authorization: Bearer header', () async {
      const token = 'my-access-token-post';
      final request = await captureRequest(
        token: token,
        baseUrl: 'https://api.example.com',
        method: 'POST',
        path: '/api/v1/plants',
      );
      expect(
        request.headers['Authorization'],
        equals('Bearer $token'),
      );
    });

    test('PATCH request carries Authorization: Bearer header', () async {
      const token = 'my-access-token-patch';
      final request = await captureRequest(
        token: token,
        baseUrl: 'https://api.example.com',
        method: 'PATCH',
        path: '/api/v1/plants/abc',
      );
      expect(
        request.headers['Authorization'],
        equals('Bearer $token'),
      );
    });

    test('token value is reflected verbatim in header', () async {
      const token = 'eyJhbGciOiJSUzI1NiJ9.payload.sig';
      final request = await captureRequest(
        token: token,
        baseUrl: 'https://api.example.com',
        method: 'GET',
        path: '/api/v1/dashboard/summary',
      );
      expect(
        request.headers['Authorization'],
        equals('Bearer $token'),
      );
    });
  });
}
