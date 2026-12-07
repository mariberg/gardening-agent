/// Tests for the async chat flow of [HttpActionLogRepository]:
/// POST (202 + turn_id) -> poll GET until done/error/timeout, and DELETE reset.
///
/// **Validates: Requirements 13.1, 13.3**
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:garden_app/auth/auth_service.dart';
import 'package:garden_app/data/http/http_action_log_repository.dart';
import 'package:garden_app/network/api_client.dart';

class _StubAuthService implements AuthService {
  @override
  Future<String> getValidIdToken() async => 'test-token';

  @override
  Future<void> signOut() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

http.Response _json(int status, Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

void main() {
  const baseUrl = 'https://api.example.com';
  const chatPath = '/api/v1/action-logs/log-1/chat';

  late List<http.Request> requests;

  HttpActionLogRepository makeRepo(
    Future<http.Response> Function(http.Request req) handler, {
    Duration pollTimeout = const Duration(seconds: 2),
  }) {
    requests = [];
    final client = ApiClient(
      authService: _StubAuthService(),
      baseUrl: baseUrl,
      httpClient: MockClient((req) {
        requests.add(req);
        return handler(req);
      }),
    );
    return HttpActionLogRepository(
      client,
      pollInterval: const Duration(milliseconds: 1),
      pollTimeout: pollTimeout,
    );
  }

  group('chatMessage polling', () {
    test('POSTs, polls while pending, then maps done to ChatResponse',
        () async {
      var polls = 0;
      final repo = makeRepo((req) async {
        if (req.method == 'POST') {
          return _json(202, {'turn_id': 'turn-1', 'status': 'pending'});
        }
        polls++;
        if (polls < 3) return _json(200, {'status': 'pending'});
        return _json(200, {
          'status': 'done',
          'reply': 'Water less often.',
          'diagnosis_card': {
            'condition_name': 'Overwatering',
            'confidence': 0.8,
            'analysis_text': 'Soggy soil',
            'actions': ['Let soil dry'],
          },
        });
      });

      final resp = await repo.chatMessage('log-1', 'Why yellow leaves?');

      expect(resp.reply, 'Water less often.');
      expect(resp.diagnosisCard?.conditionName, 'Overwatering');
      expect(polls, 3);

      final post = requests.first;
      expect(post.method, 'POST');
      expect(post.url.toString(), '$baseUrl$chatPath');
      expect(jsonDecode(post.body), {
        'message': 'Why yellow leaves?',
        'image_refs': <String>[],
      });
      final poll = requests[1];
      expect(poll.method, 'GET');
      expect(poll.url.path, chatPath);
      expect(poll.url.queryParameters['turn_id'], 'turn-1');
    });

    test('done without diagnosis_card yields null diagnosisCard', () async {
      final repo = makeRepo((req) async => req.method == 'POST'
          ? _json(202, {'turn_id': 't'})
          : _json(200, {'status': 'done', 'reply': 'Hi'}));

      final resp = await repo.chatMessage('log-1', 'hello');

      expect(resp.reply, 'Hi');
      expect(resp.diagnosisCard, isNull);
    });

    test('error status throws ApiException with the server message',
        () async {
      final repo = makeRepo((req) async => req.method == 'POST'
          ? _json(202, {'turn_id': 't'})
          : _json(200, {'status': 'error', 'error': 'Agent failed'}));

      await expectLater(
        repo.chatMessage('log-1', 'hello'),
        throwsA(isA<ApiException>()
            .having((e) => e.apiError.error, 'code', 'chat_error')
            .having((e) => e.message, 'message', 'Agent failed')),
      );
    });

    test('keeps polling past timeout then throws timeout ApiException',
        () async {
      final repo = makeRepo(
        (req) async => req.method == 'POST'
            ? _json(202, {'turn_id': 't'})
            : _json(200, {'status': 'pending'}),
        pollTimeout: const Duration(milliseconds: 30),
      );

      await expectLater(
        repo.chatMessage('log-1', 'hello'),
        throwsA(isA<ApiException>()
            .having((e) => e.apiError.error, 'code', 'timeout')),
      );
      // At least one poll happened before giving up.
      expect(requests.where((r) => r.method == 'GET'), isNotEmpty);
    });

    test('409 from POST propagates and no polling happens', () async {
      final repo = makeRepo((req) async => _json(409, {
            'error': 'turn_in_progress',
            'message': 'A reply is already pending',
            'request_id': 'r1',
          }));

      await expectLater(
        repo.chatMessage('log-1', 'hello'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 409)),
      );
      expect(requests, hasLength(1));
    });

    test('404 from POST propagates as ApiException', () async {
      final repo = makeRepo((req) async => _json(404, {
            'error': 'not_found',
            'message': 'Action log not found',
            'request_id': 'r2',
          }));

      await expectLater(
        repo.chatMessage('log-1', 'hello'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 404)),
      );
    });

    test('404 from poll (unknown turn) propagates as ApiException', () async {
      final repo = makeRepo((req) async => req.method == 'POST'
          ? _json(202, {'turn_id': 't'})
          : _json(404, {
              'error': 'not_found',
              'message': 'Unknown turn',
              'request_id': 'r3',
            }));

      await expectLater(
        repo.chatMessage('log-1', 'hello'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 404)),
      );
    });
  });

  group('resetChat', () {
    test('issues DELETE to the chat endpoint', () async {
      final repo = makeRepo((req) async => http.Response('', 204));

      await repo.resetChat('log-1');

      expect(requests, hasLength(1));
      expect(requests.single.method, 'DELETE');
      expect(requests.single.url.toString(), '$baseUrl$chatPath');
    });

    test('propagates ApiException on failure', () async {
      final repo = makeRepo((req) async => _json(404, {
            'error': 'not_found',
            'message': 'nope',
            'request_id': 'r4',
          }));

      await expectLater(
        repo.resetChat('log-1'),
        throwsA(isA<ApiException>()),
      );
    });
  });
}
