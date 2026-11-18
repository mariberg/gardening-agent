/// Property-Based Test: Property 3 — Authorization header is never set on
/// non-backend requests.
///
/// **Validates: Requirements 2.6**
///
/// For any URL that does not start with the backend base URL, a request sent
/// via [ApiClient.putRaw] must not carry an `Authorization` header.
library;

// glados re-exports package:test/test.dart, which conflicts with flutter_test's
// re-exports of the same symbols. We hide the duplicates from flutter_test and
// let glados supply group/test/expect and the matcher library.
// ignore_for_file: depend_on_referenced_packages
import 'package:flutter_test/flutter_test.dart'
    hide group, test, expect, isA, isFalse, isNotNull, isTrue;
import 'package:glados/glados.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:garden_app/network/api_client.dart';
import 'package:garden_app/auth/auth_service.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

const _backendBase = 'https://api.example.com';

/// A stub [AuthService] that returns a well-known token so the test can verify
/// the token is NOT present on non-backend requests.
class _StubAuthService implements AuthService {
  @override
  Future<String> getValidAccessToken() async => 'should-not-appear-token';

  @override
  Future<void> signOut() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ApiClient _makeClient(http.Client httpClient) => ApiClient(
      authService: _StubAuthService(),
      baseUrl: _backendBase,
      httpClient: httpClient,
    );

// ---------------------------------------------------------------------------
// Custom generators for non-backend URLs
// ---------------------------------------------------------------------------

extension NonBackendUrlAny on Any {
  /// Generates a valid-looking HTTPS URL that does NOT begin with [_backendBase].
  ///
  /// The domain is chosen from a curated list of known non-backend hosts
  /// (S3 buckets, CDNs, other services) to keep generated URLs realistic and
  /// unambiguously non-backend.
  Generator<String> get nonBackendUrl => simple(
        generate: (random, size) {
          // Well-known non-backend host prefixes
          const hosts = [
            'https://s3.amazonaws.com',
            'https://s3.us-east-1.amazonaws.com',
            'https://my-bucket.s3.amazonaws.com',
            'https://storage.googleapis.com',
            'https://cdn.example.net',
            'https://other-service.io',
            'https://presigned.s3.eu-west-1.amazonaws.com',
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
          // Shrink to the bare host prefix (still a valid non-backend URL)
          const hosts = [
            'https://s3.amazonaws.com/x',
            'https://storage.googleapis.com/x',
            'https://cdn.example.net/x',
          ];
          for (final h in hosts) {
            if (url != h) yield h;
          }
        },
      );

  /// Generates arbitrary content-type strings for the PUT body.
  Generator<String> get contentType => simple(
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
}

// ---------------------------------------------------------------------------
// Property 3: Authorization header is never set on non-backend requests
// ---------------------------------------------------------------------------

void main() {
  group('Property 3 — Authorization header is never set on non-backend requests',
      () {
    Glados(any.nonBackendUrl).test(
      'putRaw does not attach Authorization for arbitrary non-backend URLs',
      (url) async {
        // Precondition: the generated URL must not be a backend URL.
        expect(url.startsWith(_backendBase), isFalse,
            reason: 'Generator contract violated: $url starts with backend base');

        http.Request? captured;
        final mock = MockClient((req) async {
          captured = req;
          return http.Response('', 200);
        });

        final client = _makeClient(mock);

        // putRaw is the S3 presigned upload path — no auth header expected.
        await client.putRaw(url, [0xFF, 0xD8, 0xFF], 'image/jpeg');

        expect(captured, isNotNull);
        expect(
          captured!.headers.containsKey('Authorization'),
          isFalse,
          reason: 'Authorization header must NOT be present on non-backend '
              'URL: $url',
        );
        expect(
          captured!.headers.containsKey('authorization'),
          isFalse,
          reason: 'Authorization header (lowercase) must NOT be present on '
              'non-backend URL: $url',
        );
      },
    );

    Glados2(any.nonBackendUrl, any.contentType).test(
      'putRaw does not attach Authorization for any content-type on non-backend URLs',
      (url, contentType) async {
        http.Request? captured;
        final mock = MockClient((req) async {
          captured = req;
          return http.Response('', 200);
        });

        final client = _makeClient(mock);
        await client.putRaw(url, [1, 2, 3], contentType);

        expect(captured, isNotNull);
        expect(
          captured!.headers.containsKey('Authorization'),
          isFalse,
          reason: 'Authorization header must NOT be present regardless of '
              'content-type. URL: $url, Content-Type: $contentType',
        );
      },
    );

    // Concrete regression cases covering common S3 presigned URL shapes
    test(
      'putRaw does not attach Authorization to a typical S3 presigned URL',
      () async {
        const s3Url =
            'https://my-bucket.s3.us-east-1.amazonaws.com/users/1/plants/2/'
            '20240101T120000Z_action123.jpg?X-Amz-Algorithm=AWS4-HMAC-SHA256'
            '&X-Amz-Credential=AKID&X-Amz-Date=20240101T120000Z'
            '&X-Amz-Expires=300&X-Amz-SignedHeaders=host'
            '&X-Amz-Signature=abc123';

        http.Request? captured;
        final mock = MockClient((req) async {
          captured = req;
          return http.Response('', 200);
        });

        await _makeClient(mock).putRaw(s3Url, [0xFF, 0xD8], 'image/jpeg');

        expect(captured?.headers.containsKey('Authorization'), isFalse);
        expect(captured?.headers['Content-Type'], 'image/jpeg');
      },
    );
  });
}
