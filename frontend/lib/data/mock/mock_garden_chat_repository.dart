import '../../models/chat_response.dart';
import '../../repositories/garden_chat_repository.dart';

/// In-memory [GardenChatRepository] for tests and offline development.
class MockGardenChatRepository implements GardenChatRepository {
  final List<String> sent = [];
  int resets = 0;

  @override
  Future<ChatResponse> sendMessage(String message) async {
    sent.add(message);
    return ChatResponse(reply: 'You said: $message');
  }

  @override
  Future<void> resetChat() async => resets++;
}
