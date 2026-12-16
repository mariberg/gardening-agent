import '../../models/chat_response.dart';
import '../../network/api_client.dart';
import '../../repositories/garden_chat_repository.dart';
import 'chat_turn_runner.dart';

/// HTTP implementation of [GardenChatRepository] (`/api/v1/agent/chat`).
class HttpGardenChatRepository implements GardenChatRepository {
  HttpGardenChatRepository(
    this._client, {
    Duration pollInterval = const Duration(milliseconds: 1500),
    Duration pollTimeout = const Duration(minutes: 2),
  }) : _pollInterval = pollInterval,
       _pollTimeout = pollTimeout;

  static const _path = '/api/v1/agent/chat';

  final ApiClient _client;
  final Duration _pollInterval;
  final Duration _pollTimeout;

  @override
  Future<ChatResponse> sendMessage(String message) => runChatTurn(
    _client,
    _path,
    body: {'message': message},
    pollInterval: _pollInterval,
    pollTimeout: _pollTimeout,
  );

  @override
  Future<void> resetChat() async {
    try {
      await _client.delete(_path);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(0, ApiError.synthetic('network_error', e.toString()));
    }
  }
}
