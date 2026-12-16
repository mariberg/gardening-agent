import 'dart:convert';

import '../../models/chat_response.dart';
import '../../network/api_client.dart';

/// Runs one async chat turn against a chat endpoint.
///
/// `POST [path]` records the turn and answers 202 with a `turn_id`; then
/// `GET [path]?turn_id=...` is polled every [pollInterval] until the turn is
/// `done` (-> [ChatResponse]) or `error` ([ApiException]), or [pollTimeout]
/// passes ([ApiException] `timeout`). The same protocol serves the per-log
/// chat (`/action-logs/{id}/chat`) and the garden-wide chat (`/agent/chat`).
///
/// Non-[ApiException] failures are wrapped as `ApiException(0, network_error)`.
Future<ChatResponse> runChatTurn(
  ApiClient client,
  String path, {
  required Map<String, dynamic> body,
  required Duration pollInterval,
  required Duration pollTimeout,
}) async {
  try {
    final postResp = await client.post(path, body: body);
    final turnId =
        (jsonDecode(postResp.body) as Map<String, dynamic>)['turn_id']
            as String;

    final deadline = DateTime.now().add(pollTimeout);
    while (true) {
      await Future<void>.delayed(pollInterval);
      final pollResp = await client.get(
        '$path?turn_id=${Uri.encodeQueryComponent(turnId)}',
      );
      final data = jsonDecode(pollResp.body) as Map<String, dynamic>;
      switch (data['status'] as String?) {
        case 'done':
          return ChatResponse.fromJson(data);
        case 'error':
          throw ApiException.synthetic(
            0,
            'chat_error',
            data['error'] as String? ?? 'Chat turn failed',
          );
        default:
          break; // pending (or unknown): keep polling
      }
      if (!DateTime.now().isBefore(deadline)) {
        throw ApiException.synthetic(
          0,
          'timeout',
          'Timed out waiting for chat reply',
        );
      }
    }
  } on ApiException {
    rethrow;
  } catch (e) {
    throw ApiException(0, ApiError.synthetic('network_error', e.toString()));
  }
}
