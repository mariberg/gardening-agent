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
  final Duration _pollInterval;
  final Duration _pollTimeout;

  /// [pollInterval] and [pollTimeout] control chat polling and are injectable
  /// so tests can run fast.
  HttpActionLogRepository(
    this._client, {
    Duration pollInterval = const Duration(milliseconds: 1500),
    Duration pollTimeout = const Duration(minutes: 2),
  })  : _pollInterval = pollInterval,
        _pollTimeout = pollTimeout;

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
        // Send an explicit UTC instant: a local DateTime serialises without a
        // timezone offset, which the backend would store as if it were UTC.
        body: {
          ...entry.toJson(),
          'occurred_at': entry.occurredAt.toUtc().toIso8601String(),
        },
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

  /// POST /api/v1/action-logs/{actionId}/chat, then polls
  /// GET /api/v1/action-logs/{actionId}/chat?turn_id=... every
  /// [_pollInterval] until the turn is `done` or `error`, or [_pollTimeout]
  /// elapses.
  ///
  /// `done` maps to a [ChatResponse]; `error` and timeout map to
  /// [ApiException].
  /// Requirements: 13.1, 15.1
  @override
  Future<ChatResponse> chatMessage(
    String actionId,
    String message, {
    List<String> imageRefs = const [],
  }) async {
    try {
      final path = '/api/v1/action-logs/$actionId/chat';
      final postResp = await _client.post(
        path,
        body: {'message': message, 'image_refs': imageRefs},
      );
      final turnId =
          (jsonDecode(postResp.body) as Map<String, dynamic>)['turn_id']
              as String;

      final deadline = DateTime.now().add(_pollTimeout);
      while (true) {
        await Future<void>.delayed(_pollInterval);
        final pollResp = await _client
            .get('$path?turn_id=${Uri.encodeQueryComponent(turnId)}');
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
              0, 'timeout', 'Timed out waiting for chat reply');
        }
      }
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(0, ApiError.synthetic('network_error', e.toString()));
    }
  }

  /// DELETE /api/v1/action-logs/{actionId}/chat
  ///
  /// Requirements: 13.3
  @override
  Future<void> resetChat(String actionId) async {
    try {
      await _client.delete('/api/v1/action-logs/$actionId/chat');
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(0, ApiError.synthetic('network_error', e.toString()));
    }
  }
}
