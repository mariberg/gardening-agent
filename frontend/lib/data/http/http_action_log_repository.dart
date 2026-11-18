import 'dart:convert';

import '../../models/action_log_entry.dart';
import '../../models/chat_response.dart';
import '../../network/api_client.dart';
import '../../repositories/action_log_repository.dart';

/// HTTP implementation of [ActionLogRepository].
///
/// All list-returning endpoints return `[]` on 404.
/// Single-entity endpoints rethrow 404.
/// Non-[ApiException] errors are wrapped as `ApiException(0, 'network_error')`.
///
/// Requirements: 5.3, 9.1, 9.2, 9.3, 9.4, 13.1, 13.4, 15.1
class HttpActionLogRepository implements ActionLogRepository {
  final ApiClient _client;

  HttpActionLogRepository(this._client);

  /// GET /api/v1/plants/{instanceId}/action-logs?limit=...&offset=...
  ///
  /// Returns `[]` on 404 (plant not found or no logs).
  /// Requirements: 9.1, 9.2, 13.1
  @override
  Future<List<ActionLogEntry>> getLogsForPlant(
    String instanceId, {
    int limit = 20,
    int offset = 0,
  }) async {
    try {
      final resp = await _client.get(
          '/api/v1/plants/$instanceId/action-logs?limit=$limit&offset=$offset');
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return (data['entries'] as List)
          .map((j) => ActionLogEntry.fromJson(j as Map<String, dynamic>))
          .toList();
    } on ApiException catch (e) {
      if (e.statusCode == 404) return [];
      rethrow;
    } catch (e) {
      throw ApiException(0, ApiError.synthetic('network_error', e.toString()));
    }
  }

  /// POST /api/v1/plants/{entry.instanceId}/action-logs
  ///
  /// Merges the returned `action_id` from the response into the entry.
  /// Requirements: 9.3, 13.1
  @override
  Future<ActionLogEntry> createLog(ActionLogEntry entry) async {
    try {
      final resp = await _client.post(
        '/api/v1/plants/${entry.instanceId}/action-logs',
        body: entry.toJson(),
      );
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      // The API returns the created entry; merge the server-assigned action_id.
      final mergedJson = {
        ...entry.toJson(),
        ...data,
        'action_id': data['action_id'] as String? ?? entry.actionId,
      };
      return ActionLogEntry.fromJson(mergedJson);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(0, ApiError.synthetic('network_error', e.toString()));
    }
  }

  /// GET /api/v1/action-logs?type=...&resolved=...
  ///
  /// Returns `[]` on 404.
  /// Requirements: 5.3, 9.4
  @override
  Future<List<ActionLogEntry>> getFilteredLogs({
    required String type,
    bool? resolved,
    String? date,
  }) async {
    try {
      var params = 'type=$type';
      if (resolved != null) params += '&resolved=$resolved';
      if (date != null) params += '&date=$date';
      final resp = await _client.get('/api/v1/action-logs?$params');
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return (data['entries'] as List)
          .map((j) => ActionLogEntry.fromJson(j as Map<String, dynamic>))
          .toList();
    } on ApiException catch (e) {
      if (e.statusCode == 404) return [];
      rethrow;
    } catch (e) {
      throw ApiException(0, ApiError.synthetic('network_error', e.toString()));
    }
  }

  /// Delegates to [getFilteredLogs] with `type: 'issue_found'` and
  /// `resolved: false`.
  ///
  /// Requirements: 9.4
  @override
  Future<List<ActionLogEntry>> getUnresolvedIssues() =>
      getFilteredLogs(type: 'issue_found', resolved: false);

  /// Delegates to [getFilteredLogs] with `type: 'watered'` and
  /// `date: 'today'`.
  ///
  /// Requirements: 9.4
  @override
  Future<List<ActionLogEntry>> getTodaysWateringLogs() =>
      getFilteredLogs(type: 'watered', date: 'today');

  /// Delegates to [getLogsForPlant] with the given [limit].
  ///
  /// Requirements: 9.1, 9.2
  @override
  Future<List<ActionLogEntry>> getRecentLogs(
    String instanceId, {
    int limit = 5,
  }) =>
      getLogsForPlant(instanceId, limit: limit);

  /// PATCH /api/v1/action-logs/{actionId}
  ///
  /// Requirements: 13.4
  @override
  Future<void> updateLog(String actionId, Map<String, dynamic> patch) async {
    try {
      await _client.patch('/api/v1/action-logs/$actionId', body: patch);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(0, ApiError.synthetic('network_error', e.toString()));
    }
  }

  /// POST /api/v1/action-logs/{actionId}/chat
  ///
  /// Returns a [ChatResponse] parsed from the response body.
  /// Requirements: 15.1
  @override
  Future<ChatResponse> chatMessage(
    String actionId,
    String message, {
    List<String> imageRefs = const [],
  }) async {
    try {
      final resp = await _client.post(
        '/api/v1/action-logs/$actionId/chat',
        body: {'message': message, 'image_refs': imageRefs},
      );
      return ChatResponse.fromJson(
          jsonDecode(resp.body) as Map<String, dynamic>);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(0, ApiError.synthetic('network_error', e.toString()));
    }
  }
}
