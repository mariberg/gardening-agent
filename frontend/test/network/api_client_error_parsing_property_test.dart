/// Property 4: Error response parsing produces consistent ApiException
///
/// Validates: Requirements 3.1, 3.2, 3.3, 3.4
///
/// For ANY HTTP response with a 4xx or 5xx status code, parsing must produce
/// an ApiException whose:
///   - statusCode matches the HTTP status
///   - apiError.error is a non-null string
///   - apiError.message is a non-null string
///   - apiError.requestId is a non-null string
///
/// This holds regardless of whether the body is:
///   - valid JSON with all required ApiError fields
///   - valid JSON with partial / missing fields
///   - invalid (non-JSON) text
///   - empty
library;

import 'dart:convert';

import 'package:glados/glados.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:garden_app/network/api_client.dart';
import 'package:garden_app/auth/auth_service.dart';

// ---------------------------------------------------------------------------
// Stub AuthService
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
// Generators
// ---------------------------------------------------------------------------

/// HTTP error status codes in [400, 599].
final _errorStatusGen = any.intInRange(400, 600);

/// A complete, well-formed ApiError JSON body.
Generator<String> _fullJsonBodyGen() => any.combine3(
      any.letters,       // error field value
      any.letters,       // message field value
      any.letters,       // request_id field value
      (error, message, requestId) => jsonEncode({
        'error': error.isEmpty ? 'e' : error,
        'message': message.isEmpty ? 'm' : message,
        'request_id': requestId,
      }),
    );

/// JSON body missing one or more required fields (partial JSON).
final _partialJsonBodyGen = any.choose([
  '{}',
  '{"error":"only_error"}',
  '{"message":"only_message"}',
  '{"request_id":"only_rid"}',
  '{"error":"e","message":"m"}',
  '{"error":"e","request_id":"rid"}',
  '{"message":"m","request_id":"rid"}',
]);

/// Non-JSON strings (text that cannot be decoded as JSON).
final _invalidJsonBodyGen = any.choose([
  'not json at all',
  '<html>Bad Gateway</html>',
  'null',          // jsonDecode succeeds but result is not Map
  '[]',            // jsonDecode succeeds but cast to Map fails
  '42',            // primitive, not a map
  'true',
  '',
]);

/// Picks one of the three body categories non-deterministically.
final _anyBodyGen = any.either(
  _fullJsonBodyGen(),
  _partialJsonBodyGen,
  _invalidJsonBodyGen,
);

// ---------------------------------------------------------------------------
// Helper
// ---------------------------------------------------------------------------

/// Creates an [ApiClient] whose underlying HTTP client always returns a
/// response with [statusCode] and [body].
ApiClient _clientThatReturns(int statusCode, String body) {
  final mock = MockClient(
    (_) async => http.Response(body, statusCode),
  );
  return ApiClient(
    authService: _StubAuthService(),
    baseUrl: 'https://api.example.com',
    httpClient: mock,
  );
}

// ---------------------------------------------------------------------------
// Property test
// ---------------------------------------------------------------------------

void main() {
  group(
      'Property 4: Error response parsing produces consistent ApiException',
      () {
    // -------------------------------------------------------------------------
    // P4-A: statusCode in ApiException matches the HTTP response status
    // -------------------------------------------------------------------------
    Glados2(_errorStatusGen, _anyBodyGen).test(
      'P4-A — statusCode matches HTTP status for any body',
      (statusCode, body) async {
        final client = _clientThatReturns(statusCode, body);
        try {
          await client.get('/api/v1/anything');
          fail('Expected ApiException to be thrown for status $statusCode');
        } on ApiException catch (e) {
          expect(
            e.statusCode,
            equals(statusCode),
            reason:
                'ApiException.statusCode should equal the HTTP status code',
          );
        }
      },
    );

    // -------------------------------------------------------------------------
    // P4-B: apiError.error is always a non-null, non-empty string
    // -------------------------------------------------------------------------
    Glados2(_errorStatusGen, _anyBodyGen).test(
      'P4-B — apiError.error is a non-null string for any status/body',
      (statusCode, body) async {
        final client = _clientThatReturns(statusCode, body);
        try {
          await client.get('/api/v1/anything');
          fail('Expected ApiException for status $statusCode');
        } on ApiException catch (e) {
          // Requirement 3.3: error field must be a non-null string
          expect(
            e.apiError.error,
            isA<String>(),
            reason: 'apiError.error must be a String',
          );
        }
      },
    );

    // -------------------------------------------------------------------------
    // P4-C: apiError.message is always a non-null string
    // -------------------------------------------------------------------------
    Glados2(_errorStatusGen, _anyBodyGen).test(
      'P4-C — apiError.message is a non-null string for any status/body',
      (statusCode, body) async {
        final client = _clientThatReturns(statusCode, body);
        try {
          await client.get('/api/v1/anything');
          fail('Expected ApiException for status $statusCode');
        } on ApiException catch (e) {
          // Requirement 3.3: message field must be a non-null string
          expect(
            e.apiError.message,
            isA<String>(),
            reason: 'apiError.message must be a String',
          );
        }
      },
    );

    // -------------------------------------------------------------------------
    // P4-D: apiError.requestId is always a non-null string
    // -------------------------------------------------------------------------
    Glados2(_errorStatusGen, _anyBodyGen).test(
      'P4-D — apiError.requestId is a non-null string for any status/body',
      (statusCode, body) async {
        final client = _clientThatReturns(statusCode, body);
        try {
          await client.get('/api/v1/anything');
          fail('Expected ApiException for status $statusCode');
        } on ApiException catch (e) {
          // Requirement 3.3: requestId field must be a non-null string
          expect(
            e.apiError.requestId,
            isA<String>(),
            reason: 'apiError.requestId must be a String',
          );
        }
      },
    );

    // -------------------------------------------------------------------------
    // P4-E: Malformed bodies always fall back to synthetic parse_error
    // -------------------------------------------------------------------------
    Glados(_errorStatusGen).test(
      'P4-E — invalid JSON body always produces parse_error ApiException',
      (statusCode) async {
        final client = _clientThatReturns(statusCode, 'not valid json !!');
        try {
          await client.get('/api/v1/anything');
          fail('Expected ApiException for status $statusCode');
        } on ApiException catch (e) {
          expect(
            e.statusCode,
            equals(statusCode),
          );
          expect(
            e.apiError.error,
            equals('parse_error'),
            reason:
                'Malformed body should produce synthetic parse_error (Req 3.2)',
          );
          expect(
            e.apiError.message,
            isA<String>(),
          );
          expect(
            e.apiError.requestId,
            isA<String>(),
          );
        }
      },
    );

    // -------------------------------------------------------------------------
    // P4-F: Empty body always falls back to synthetic parse_error
    // -------------------------------------------------------------------------
    Glados(_errorStatusGen).test(
      'P4-F — empty body always produces parse_error ApiException',
      (statusCode) async {
        final client = _clientThatReturns(statusCode, '');
        try {
          await client.get('/api/v1/anything');
          fail('Expected ApiException for status $statusCode');
        } on ApiException catch (e) {
          expect(e.statusCode, equals(statusCode));
          expect(e.apiError.error, equals('parse_error'));
          expect(e.apiError.message, isA<String>());
          expect(e.apiError.requestId, isA<String>());
        }
      },
    );

    // -------------------------------------------------------------------------
    // P4-G: Well-formed JSON preserves the server-supplied field values
    // -------------------------------------------------------------------------
    Glados(_errorStatusGen).test(
      'P4-G — well-formed JSON body preserves error/message/request_id values',
      (statusCode) async {
        const body =
            '{"error":"not_found","message":"Resource missing","request_id":"req-123"}';
        final client = _clientThatReturns(statusCode, body);
        try {
          await client.get('/api/v1/anything');
          fail('Expected ApiException for status $statusCode');
        } on ApiException catch (e) {
          expect(e.statusCode, equals(statusCode));
          expect(e.apiError.error, equals('not_found'));
          expect(e.apiError.message, equals('Resource missing'));
          expect(e.apiError.requestId, equals('req-123'));
        }
      },
    );
  });
}
