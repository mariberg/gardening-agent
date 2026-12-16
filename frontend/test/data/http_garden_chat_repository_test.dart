/// [HttpGardenChatRepository]: POST /api/v1/agent/chat, poll until done, and
/// DELETE to reset.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/auth/auth_service.dart';
import 'package:garden_app/data/http/http_garden_chat_repository.dart';
import 'package:garden_app/network/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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
  const chatPath = '/api/v1/agent/chat';
  late List<http.Request> requests;

  HttpGardenChatRepository makeRepo(
    Future<http.Response> Function(http.Request req) handler, {
    Duration pollTimeout = const Duration(seconds: 2),
  }) {
    requests = [];
    return HttpGardenChatRepository(
      ApiClient(
        authService: _StubAuthService(),
        baseUrl: 'https://api.example.com',
        httpClient: MockClient((req) {
          requests.add(req);
          return handler(req);
        }),
      ),
      pollInterval: const Duration(milliseconds: 1),
      pollTimeout: pollTimeout,
    );
  }

  test(
    'sends the message, polls while pending, then returns the reply',
    () async {
      var polls = 0;
      final repo = makeRepo((req) async {
        if (req.method == 'POST') {
          return _json(202, {'turn_id': 'turn-1', 'status': 'pending'});
        }
        polls++;
        return polls < 3
            ? _json(200, {'status': 'pending'})
            : _json(200, {
                'status': 'done',
                'reply': 'Water the rose.',
                'diagnosis_card': null,
              });
      });

      final resp = await repo.sendMessage('What needs water?');

      expect(resp.reply, 'Water the rose.');
      expect(polls, 3);
      final post = requests.first;
      expect(post.method, 'POST');
      expect(post.url.path, chatPath);
      expect(jsonDecode(post.body), {'message': 'What needs water?'});
      expect(requests[1].method, 'GET');
      expect(requests[1].url.path, chatPath);
      expect(requests[1].url.queryParameters['turn_id'], 'turn-1');
    },
  );

  test('an error turn throws with the server message', () async {
    final repo = makeRepo(
      (req) async => req.method == 'POST'
          ? _json(202, {'turn_id': 't'})
          : _json(200, {'status': 'error', 'error': 'Agent failed'}),
    );

    await expectLater(
      repo.sendMessage('hi'),
      throwsA(
        isA<ApiException>()
            .having((e) => e.apiError.error, 'code', 'chat_error')
            .having((e) => e.message, 'message', 'Agent failed'),
      ),
    );
  });

  test('a turn already in progress surfaces the 409', () async {
    final repo = makeRepo(
      (_) async => _json(409, {
        'error': 'turn_in_progress',
        'message': 'Still answering.',
        'request_id': 'r',
      }),
    );

    await expectLater(
      repo.sendMessage('hi'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)),
    );
  });

  test('gives up with a timeout if the turn never finishes', () async {
    final repo = makeRepo(
      (req) async => req.method == 'POST'
          ? _json(202, {'turn_id': 't'})
          : _json(200, {'status': 'pending'}),
      pollTimeout: const Duration(milliseconds: 30),
    );

    await expectLater(
      repo.sendMessage('hi'),
      throwsA(
        isA<ApiException>().having((e) => e.apiError.error, 'code', 'timeout'),
      ),
    );
  });

  test('resetChat sends DELETE to the chat path', () async {
    final repo = makeRepo((_) async => _json(200, {'status': 'deleted'}));

    await repo.resetChat();

    expect(requests.single.method, 'DELETE');
    expect(requests.single.url.path, chatPath);
  });
}
