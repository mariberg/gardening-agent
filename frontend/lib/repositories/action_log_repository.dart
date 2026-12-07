import '../models/action_log_entry.dart';
import '../models/chat_response.dart';

abstract class ActionLogRepository {
  Future<List<ActionLogEntry>> getLogsForPlant(String instanceId,
      {int limit = 20, int offset = 0});
  Future<ActionLogEntry> createLog(ActionLogEntry entry);
  Future<List<ActionLogEntry>> getRecentLogs(String instanceId, {int limit = 5});
  Future<List<ActionLogEntry>> getUnresolvedIssues();
  Future<List<ActionLogEntry>> getTodaysWateringLogs();

  /// PATCH /api/v1/action-logs/{actionId}
  Future<void> updateLog(String actionId, Map<String, dynamic> patch);

  /// POST /api/v1/action-logs/{actionId}/chat (202 + turn_id), then polls
  /// GET /api/v1/action-logs/{actionId}/chat?turn_id=... until the turn is
  /// done or errors. Throws [ApiException] on error or timeout.
  Future<ChatResponse> chatMessage(String actionId, String message,
      {List<String> imageRefs = const []});

  /// DELETE /api/v1/action-logs/{actionId}/chat
  ///
  /// Deletes the chat thread for the given action log.
  Future<void> resetChat(String actionId);

  /// GET /api/v1/action-logs?type=...&resolved=...&date=...
  Future<List<ActionLogEntry>> getFilteredLogs({
    required String type,
    bool? resolved,
    String? date,
  });
}
