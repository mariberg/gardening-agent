import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:garden_app/network/api_client.dart';
import 'package:garden_app/auth/auth_service.dart';

/// Minimal stub that satisfies the [AuthService] interface.
class _StubAuthService implements AuthService {
  _StubAuthService();

  @override
  Future<String> getValidAccessToken() async => 'test-token';

  @override
  Future<void> signOut() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const baseUrl = 'https://api.example.com';

  ApiClient makeClient(http.Client httpClient) => ApiClient(
        authService: _StubAuthService(),
        baseUrl: baseUrl,
        httpClient: httpClient,
      );

  // ---------------------------------------------------------------------------
  // patch()
  // ---------------------------------------------------------------------------
  group('patch()', () {
    test('sends PATCH request with Authorization header', () async {
      http.Request? captured;
      final mock = MockClient((req) async {
        captured = req;
        return http.Response('{}', 200);
      });

      await makeClient(mock).patch('/api/v1/test', body: {'key': 'value'});

      expect(captured?.method, 'PATCH');
      expect(captured?.url.toString(), '$baseUrl/api/v1/test');
      expect(captured?.headers['Authorization'], 'Bearer test-token');
      expect(captured?.headers['Content-Type'], contains('application/json'));
    });
  });

  // ---------------------------------------------------------------------------
  // putRaw()
  // ---------------------------------------------------------------------------
  group('putRaw()', () {
    test('sends PUT to arbitrary URL without Authorization header', () async {
      http.Request? captured;
      final mock = MockClient((req) async {
        captured = req;
        return http.Response('', 200);
      });

      final client = makeClient(mock);
      await client.putRaw(
          'https://s3.amazonaws.com/bucket/key', [1, 2, 3], 'image/jpeg');

      expect(captured?.method, 'PUT');
      expect(captured?.url.toString(), 'https://s3.amazonaws.com/bucket/key');
      expect(captured?.headers.containsKey('Authorization'), isFalse);
      expect(captured?.headers['Content-Type'], 'image/jpeg');
      expect(captured?.bodyBytes, [1, 2, 3]);
    });
  });

  // ---------------------------------------------------------------------------
  // _checkResponse() via _send()
  // ---------------------------------------------------------------------------
  group('_checkResponse()', () {
    test('throws ApiException with parsed ApiError on 4xx JSON body', () async {
      final mock = MockClient((_) async => http.Response(
            '{"error":"not_found","message":"Not found","request_id":"abc"}',
            404,
          ));

      expect(
        () => makeClient(mock).get('/api/v1/missing'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => e.apiError.error, 'error', 'not_found')
            .having((e) => e.apiError.message, 'message', 'Not found')
            .having((e) => e.apiError.requestId, 'requestId', 'abc')),
      );
    });

    test('throws ApiException with parse_error on malformed JSON body', () async {
      final mock = MockClient((_) async => http.Response('not json', 500));

      expect(
        () => makeClient(mock).get('/api/v1/broken'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.apiError.error, 'error', 'parse_error')),
      );
    });

    test('throws ApiException with parse_error on empty body', () async {
      final mock = MockClient((_) async => http.Response('', 503));

      expect(
        () => makeClient(mock).get('/api/v1/empty'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 503)
            .having((e) => e.apiError.error, 'error', 'parse_error')),
      );
    });

    test('does not throw on 2xx response', () async {
      final mock =
          MockClient((_) async => http.Response('{"ok":true}', 200));

      final resp = await makeClient(mock).get('/api/v1/ok');
      expect(resp.statusCode, 200);
    });
  });

  // ---------------------------------------------------------------------------
  // Timeout handling
  // ---------------------------------------------------------------------------
  group('timeout handling', () {
    test('wraps TimeoutException as ApiException with error: timeout', () async {
      // Simulate a timeout by throwing TimeoutException directly in the mock.
      final throwingMock = MockClient((_) => Future.error(TimeoutException('timeout')));

      expect(
        () => makeClient(throwingMock).get('/api/v1/slow'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 0)
            .having((e) => e.apiError.error, 'error', 'timeout')),
      );
    });
  });

  // ---------------------------------------------------------------------------
  // Network error handling
  // ---------------------------------------------------------------------------
  group('network error handling', () {
    test('wraps SocketException as ApiException with error: network_error',
        () async {
      final mock = MockClient(
          (_) => Future.error(const SocketException('connection refused')));

      expect(
        () => makeClient(mock).get('/api/v1/unreachable'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 0)
            .having((e) => e.apiError.error, 'error', 'network_error')),
      );
    });

    test('wraps ClientException as ApiException with error: network_error',
        () async {
      final mock = MockClient(
          (_) => Future.error(http.ClientException('connection reset')));

      expect(
        () => makeClient(mock).get('/api/v1/reset'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 0)
            .having((e) => e.apiError.error, 'error', 'network_error')),
      );
    });
  });
}
