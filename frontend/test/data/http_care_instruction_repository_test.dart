/// Tests for [HttpCareInstructionRepository.createInstruction].
library;

import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:garden_app/auth/auth_service.dart';
import 'package:garden_app/data/http/http_care_instruction_repository.dart';
import 'package:garden_app/models/care_instruction.dart';
import 'package:garden_app/network/api_client.dart';

class _StubAuthService implements AuthService {
  @override
  Future<String> getValidIdToken() async => 'test-token';
  @override
  Future<void> signOut() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late List<http.Request> requests;

  HttpCareInstructionRepository makeRepo(
      Future<http.Response> Function(http.Request) handler) {
    requests = [];
    return HttpCareInstructionRepository(ApiClient(
      authService: _StubAuthService(),
      baseUrl: 'https://api.example.com',
      httpClient: MockClient((req) {
        requests.add(req);
        return handler(req);
      }),
    ));
  }

  test('createInstruction POSTs the fields and returns the saved instruction',
      () async {
    final repo = makeRepo((_) async => http.Response(
          jsonEncode({
            'instruction_id': 'ci-1',
            'ai_verified': false,
            'ai_confidence': null,
            'review_status': 'pending',
          }),
          201,
          headers: {'content-type': 'application/json'},
        ));

    final created = await repo.createInstruction(
      speciesId: 'plant#rose',
      title: 'Summer pruning',
      body: 'Pinch out sideshoots.',
      sourceType: SourceType.forum,
      sourceUrl: 'https://example.com',
    );

    expect(requests.single.method, 'POST');
    expect(requests.single.url.path, '/api/v1/care-instructions');
    final sent = jsonDecode(requests.single.body) as Map<String, dynamic>;
    expect(sent['species_id'], 'plant#rose');
    expect(sent['title'], 'Summer pruning');
    expect(sent['body'], 'Pinch out sideshoots.');
    expect(sent['source_type'], 'forum');
    expect(sent['source_url'], 'https://example.com');
    // The client never sends a garden id; the backend takes it from the token.
    expect(sent.containsKey('garden_id'), isFalse);

    expect(created.instructionId, 'ci-1');
    expect(created.title, 'Summer pruning');
    expect(created.sourceType, SourceType.forum);
    expect(created.aiVerified, isFalse);
  });

  test('createInstruction omits source_url when not given', () async {
    final repo = makeRepo((_) async => http.Response(
          jsonEncode({'instruction_id': 'ci-2'}),
          201,
          headers: {'content-type': 'application/json'},
        ));

    await repo.createInstruction(
      speciesId: 'plant#rose',
      title: 'T',
      body: 'B',
      sourceType: SourceType.other,
    );

    final sent = jsonDecode(requests.single.body) as Map<String, dynamic>;
    expect(sent.containsKey('source_url'), isFalse);
  });

  test('createInstruction propagates API errors', () async {
    final repo = makeRepo((_) async => http.Response(
          jsonEncode({'error': 'missing_field', 'message': 'nope'}),
          400,
          headers: {'content-type': 'application/json'},
        ));

    expect(
      () => repo.createInstruction(
        speciesId: 'plant#rose',
        title: 'T',
        body: 'B',
        sourceType: SourceType.other,
      ),
      throwsA(isA<ApiException>()),
    );
  });
}
