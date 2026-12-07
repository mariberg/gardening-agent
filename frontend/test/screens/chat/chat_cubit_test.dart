/// Tests for [ChatCubit]: pending state, send gating, error handling, reset.
///
/// **Validates: Requirements 13.1, 13.2, 13.3**
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:garden_app/data/mock/mock_action_log_repository.dart';
import 'package:garden_app/models/chat_response.dart';
import 'package:garden_app/network/api_client.dart';
import 'package:garden_app/screens/chat/chat_cubit.dart';

/// Repository whose chat/reset calls are controlled by the test.
class _FakeRepo extends MockActionLogRepository {
  Completer<ChatResponse>? chatCompleter;
  Object? resetError;
  int chatCalls = 0;
  int resetCalls = 0;
  final sent = <String>[];

  @override
  Future<ChatResponse> chatMessage(String actionId, String message,
      {List<String> imageRefs = const []}) {
    chatCalls++;
    sent.add(message);
    chatCompleter = Completer<ChatResponse>();
    return chatCompleter!.future;
  }

  @override
  Future<void> resetChat(String actionId) async {
    resetCalls++;
    if (resetError != null) throw resetError!;
  }
}

void main() {
  late _FakeRepo repo;
  late ChatCubit cubit;

  setUp(() {
    repo = _FakeRepo();
    cubit = ChatCubit(repo, 'log-1');
  });

  tearDown(() => cubit.dispose());

  test('isPending is true while in flight and canSend is false', () async {
    expect(cubit.isPending, isFalse);
    expect(cubit.canSend, isTrue);

    final future = cubit.sendMessage('hello');
    expect(cubit.isPending, isTrue);
    expect(cubit.canSend, isFalse);
    expect(cubit.messages.single.isUser, isTrue);
    expect(cubit.messages.single.text, 'hello');

    repo.chatCompleter!.complete(const ChatResponse(reply: 'hi there'));
    await future;

    expect(cubit.isPending, isFalse);
    expect(cubit.canSend, isTrue);
    expect(cubit.messages, hasLength(2));
    expect(cubit.messages.last.isUser, isFalse);
    expect(cubit.messages.last.text, 'hi there');
    expect(cubit.messages.last.isError, isFalse);
  });

  test('sends are ignored while pending and for blank text', () async {
    final future = cubit.sendMessage('first');
    await cubit.sendMessage('second');
    await cubit.sendMessage('   ');

    expect(repo.chatCalls, 1);
    expect(repo.sent, ['first']);

    repo.chatCompleter!.complete(const ChatResponse(reply: 'ok'));
    await future;
    await cubit.sendMessage('   ');
    expect(repo.chatCalls, 1);
  });

  test('notifies listeners when pending starts and ends', () async {
    final pendingValues = <bool>[];
    cubit.addListener(() => pendingValues.add(cubit.isPending));

    final future = cubit.sendMessage('hello');
    repo.chatCompleter!.complete(const ChatResponse(reply: 'ok'));
    await future;

    expect(pendingValues.first, isTrue);
    expect(pendingValues.last, isFalse);
  });

  test('ApiException becomes an error message and clears pending', () async {
    final future = cubit.sendMessage('hello');
    repo.chatCompleter!.completeError(
        ApiException.synthetic(409, 'turn_in_progress', 'Already pending'));
    await future;

    expect(cubit.isPending, isFalse);
    expect(cubit.messages.last.isError, isTrue);
    expect(cubit.messages.last.text, 'Already pending');
    expect(cubit.canSend, isTrue);
  });

  test('unexpected exception becomes a generic error message', () async {
    final future = cubit.sendMessage('hello');
    repo.chatCompleter!.completeError(StateError('boom'));
    await future;

    expect(cubit.isPending, isFalse);
    expect(cubit.messages.last.isError, isTrue);
    expect(cubit.messages.last.text, contains('Something went wrong'));
  });

  test('resetChat calls the repo and clears messages', () async {
    final future = cubit.sendMessage('hello');
    repo.chatCompleter!.complete(const ChatResponse(reply: 'ok'));
    await future;
    expect(cubit.messages, isNotEmpty);

    await cubit.resetChat();

    expect(repo.resetCalls, 1);
    expect(cubit.messages, isEmpty);
    expect(cubit.isResetting, isFalse);
  });

  test('resetChat is a no-op while a turn is pending', () async {
    final future = cubit.sendMessage('hello');

    await cubit.resetChat();
    expect(repo.resetCalls, 0);
    expect(cubit.messages, hasLength(1));

    repo.chatCompleter!.complete(const ChatResponse(reply: 'ok'));
    await future;
  });

  test('resetChat failure keeps messages and adds an error', () async {
    final future = cubit.sendMessage('hello');
    repo.chatCompleter!.complete(const ChatResponse(reply: 'ok'));
    await future;

    repo.resetError = ApiException.synthetic(404, 'not_found', 'Gone');
    await cubit.resetChat();

    expect(cubit.messages, hasLength(3));
    expect(cubit.messages.last.isError, isTrue);
    expect(cubit.messages.last.text, 'Gone');
    expect(cubit.isResetting, isFalse);
  });
}
