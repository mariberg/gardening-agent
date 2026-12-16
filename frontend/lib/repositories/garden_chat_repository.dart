import '../models/chat_response.dart';

/// The garden-wide chat: one conversation per garden, about the garden as a
/// whole rather than a single action log.
abstract class GardenChatRepository {
  /// POST /api/v1/agent/chat (202 + turn_id), then polls
  /// GET /api/v1/agent/chat?turn_id=... until the turn is done or errors.
  /// Throws [ApiException] on error or timeout.
  Future<ChatResponse> sendMessage(String message);

  /// DELETE /api/v1/agent/chat — forgets the conversation on the server.
  Future<void> resetChat();
}
