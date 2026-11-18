/// Property-Based Test — Property 3: Authorization header is never set on
/// non-backend requests.
///
/// **Property 3: Authorization header is never set on non-backend requests**
/// **Validates: Requirements 2.6**
///
/// For any URL that does not start with [AppConfig.apiGatewayUrl] (the backend
/// base URL), the request constructed by [ApiClient.putRaw] must NOT carry an
/// `Authorization` header. This verifies that S3 presigned upload calls and any
/// other non-backend HTTP calls are never inadvertently authenticated.
library;

// glados re-exports package:test/test.dart symbols that clash with flutter_test.
// We hide the duplicates from flutter_test and let glados supply them.
// ignore_for_file: depend_on_referenced_packages
import 'package:flutter_test/flutter_test.dart'
    hide group, test, expect, isA, isFalse, isNotNull, isTrue;
import 'package:glados/glados.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:garden_app/network/api_client.dart';
import 'package:garden_app/auth/auth_service.dart';

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

/// The backend base URL used to initialise [ApiClient] in all tests.
const _backendBase = 'https://api.example.com';

// ---------------------------------------------------------------------------
// Stub AuthService
// ---------------------------------------------------------------------------

/// Stub that returns a sentinel token so the test can confirm this value does
/// NOT appear in requests to non-backend URLs.
class _StubAuthService implements AuthService {
  static const sentinelToken = 'SENTINEL-SHOULD-NOT-APPEAR';

  @override
  Future<String> getValidAccessToken() async => sentinelToken;

  @override
  Future<void> signOut() async {}

  @override
  Future<void> restoreSession() async {}

  @override
  Future<void> signIn(String email, String password) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ---------------------------------------------------------------------------
// Factory helper
// ---------------------------------------------------------------------------

ApiClient _makeClient(http.Client httpClient) => ApiClient(
      authService: _StubAuthService(),
      baseUrl: _backendBase,
      httpClient: httpClient,
    );

// ---------------------------------------------------------------------------
// Custom generators
// ---------------------------------------------------------------------------

extension _NonBackendGenerators on Any {
  /// Generates HTTPS URLs that are guaranteed NOT to start with [_backendBase].
  ///
  /// Uses a curated set of realistic non-backend host prefixes (S3 buckets,
  /// CDNs, third-party services) to reflect real-world presigned URL shapes.
  Generator<String> get nonBackendUrl => simple(
        generate: (random, size) {
          const hosts = [
            'https://s3.amazonaws.com',
            'https://s3.us-east-1.amazonaws.com',
            'https://my-bucket.s3.amazonaws.com',
            'https://storage.googleapis.com',
            'https://cdn.example.net',
            'https://other-service.io',
            'https://presigned.s3.eu-west-1.amazonaws.com',
            'https://assets.cdn.io',
          ];
          final host = hosts[random.nextInt(hosts.length)];

          // Generate a short alphanumeric path segment
          const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
          final pathLen = 4 + random.nextInt(size.clamp(1, 20));
          final path = List.generate(
            pathLen,
            (_) => chars[random.nextInt(chars.length)],
          ).join();

          return '$host/$path';
        },
        shrink: (url) sync* {
          // Shrink to the shortest possible valid non-backend URL
          const minimal = [
            'https://s3.amazonaws.com/x',
            'https://storage.googleapis.com/x',
            'https://cdn.example.net/x',
          ];
          for (final m in minimal) {
            if (url != m) yield m;
          }
        },
      );

  /// Generates common MIME types for the PUT body content-type header.
  Generator<String> get mimeType => simple(
        generate: (random, size) {
          const types = [
            'image/jpeg',
            'image/png',
            'image/webp',
            'application/octet-stream',
            'video/mp4',
          ];
          return types[random.nextInt(types.length)];
        },
        shrink: (_) sync* {
          yield 'image/jpeg';
        },
      );

  /// Generates small non-empty byte payloads for the PUT body.
  Generator<List<int>> get smallBytes => simple(
        generate: (random, size) {
          final len = 1 + random.nextInt(size.clamp(1, 8));
          return List.generate(len, (_) => random.nextInt(256));
        },
        shrink: (bytes) sync* {
          if (bytes.length > 1) yield bytes.sublist(0, bytes.length - 1);
          if (bytes.isNotEmpty) yield [0];
        },
      );
}

// ---------------------------------------------------------------------------
// Property 3 — Authorization header is never set on non-backend requests
// ---------------------------------------------------------------------------

void main() {
  group(
      'Property 3 — Authorization header is never set on non-backend requests',
      () {
    // -----------------------------------------------------------------------
    // Core PBT: arbitrary non-backend URL + fixed bytes
    // -----------------------------------------------------------------------
    Glados(any.nonBackendUrl).test(
      'putRaw does not attach Authorization for arbitrary non-backend URLs',
      (url) async {
        // Precondition: generated URL must not be a backend URL
        expect(url.startsWith(_backendBase), isFalse,
            reason: 'Generator invariant violated: $url starts with backend base');

        http.Request? captured;
        final mock = MockClient((req) async {
          captured = req;
          return http.Response('', 200);
        });

        await _makeClient(mock).putRaw(url, [0xFF, 0xD8, 0xFF], 'image/jpeg');

        expect(captured, isNotNull);

        // Check both canonical and lowercase forms — HTTP headers are case-insensitive
        expect(
          captured!.headers.containsKey('Authorization'),
          isFalse,
          reason: 'Authorization header (mixed-case) must NOT be present '
              'for non-backend URL: $url',
        );
        expect(
          captured!.headers.containsKey('authorization'),
          isFalse,
          reason: 'Authorization header (lowercase) must NOT be present '
              'for non-backend URL: $url',
        );
      },
    );

    // -----------------------------------------------------------------------
    // PBT: arbitrary non-backend URL × arbitrary content-type
    // -----------------------------------------------------------------------
    Glados2(any.nonBackendUrl, any.mimeType).test(
      'putRaw does not attach Authorization regardless of content-type',
      (url, contentType) async {
        http.Request? captured;
        final mock = MockClient((req) async {
          captured = req;
          return http.Response('', 200);
        });

        await _makeClient(mock).putRaw(url, [1, 2, 3], contentType);

        expect(captured, isNotNull);
        expect(
          captured!.headers.containsKey('Authorization'),
          isFalse,
          reason: 'Authorization header must NOT be present regardless of '
              'content-type. URL: $url, Content-Type: $contentType',
        );
        // Also verify the correct Content-Type WAS set
        expect(
          captured!.headers['Content-Type'],
          equals(contentType),
          reason: 'Content-Type header must be forwarded to the request',
        );
      },
    );

    // -----------------------------------------------------------------------
    // PBT: arbitrary non-backend URL × arbitrary bytes
    // -----------------------------------------------------------------------
    Glados2(any.nonBackendUrl, any.smallBytes).test(
      'putRaw does not attach Authorization for arbitrary byte payloads',
      (url, bytes) async {
        http.Request? captured;
        final mock = MockClient((req) async {
          captured = req;
          return http.Response('', 200);
        });

        await _makeClient(mock).putRaw(url, bytes, 'image/jpeg');

        expect(captured, isNotNull);
        expect(
          captured!.headers.containsKey('Authorization'),
          isFalse,
          reason: 'Authorization header must NOT be present for any byte '
              'payload. URL: $url',
        );
        // Byte payload must be forwarded unchanged
        expect(
          captured!.bodyBytes,
          equals(bytes),
          reason: 'putRaw must forward the provided bytes unchanged',
        );
      },
    );

    // -----------------------------------------------------------------------
    // Concrete regression: typical S3 presigned URL shape
    // -----------------------------------------------------------------------
    test(
      'putRaw does not attach Authorization to a realistic S3 presigned URL',
      () async {
        const s3Url =
            'https://my-bucket.s3.us-east-1.amazonaws.com/users/1/plants/2/'
            '20240101T120000Z_action123.jpg'
            '?X-Amz-Algorithm=AWS4-HMAC-SHA256'
            '&X-Amz-Credential=AKID&X-Amz-Date=20240101T120000Z'
            '&X-Amz-Expires=300&X-Amz-SignedHeaders=host'
            '&X-Amz-Signature=abc123';

        http.Request? captured;
        final mock = MockClient((req) async {
          captured = req;
          return http.Response('', 200);
        });

        await _makeClient(mock).putRaw(s3Url, [0xFF, 0xD8], 'image/jpeg');

        expect(captured, isNotNull);
        expect(
          captured!.headers.containsKey('Authorization'),
          isFalse,
          reason: 'Authorization must not be present on S3 presigned PUT',
        );
        expect(captured!.headers['Content-Type'], equals('image/jpeg'));
      },
    );

    // -----------------------------------------------------------------------
    // Concrete regression: sentinel token must not appear in any form
    // -----------------------------------------------------------------------
    test(
      'putRaw does not embed the sentinel auth token in any header value',
      () async {
        const nonBackendUrl = 'https://cdn.example.net/upload/photo.jpg';

        http.Request? captured;
        final mock = MockClient((req) async {
          captured = req;
          return http.Response('', 200);
        });

        await _makeClient(mock)
            .putRaw(nonBackendUrl, [0x01], 'application/octet-stream');

        expect(captured, isNotNull);

        // No header value should contain the sentinel token
        final allValues = captured!.headers.values.join(' ');
        expect(
          allValues.contains(_StubAuthService.sentinelToken),
          isFalse,
          reason: 'Sentinel auth token must not appear in any header on '
              'a non-backend request',
        );
      },
    );
  });
}
