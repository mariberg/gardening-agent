import 'dart:convert';

import '../../models/bulk_log_result.dart';
import '../../models/watering_due_plant.dart';
import '../../network/api_client.dart';
import '../../repositories/watering_repository.dart';

/// HTTP implementation of [WateringRepository] that calls the live REST API.
///
/// Requirements 11.1, 12.1, 12.2, 12.3, 19.2.
class HttpWateringRepository implements WateringRepository {
  final ApiClient _client;

  HttpWateringRepository(this._client);

  /// GET /api/v1/watering/due — returns plants that are due for watering.
  ///
  /// Returns an empty list when the endpoint responds with 404.
  /// Rethrows all other [ApiException]s.
  @override
  Future<List<WateringDuePlant>> getDuePlants() async {
    try {
      final resp = await _client.get('/api/v1/watering/due');
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return (data['due_plants'] as List)
          .map((j) => WateringDuePlant.fromJson(j as Map<String, dynamic>))
          .toList();
    } on ApiException catch (e) {
      if (e.statusCode == 404) return [];
      rethrow;
    }
  }

  /// POST /api/v1/watering/bulk-log — records watering events for multiple plants.
  ///
  /// [instanceIds] — list of plant instance IDs that were watered.
  /// [occurredAt] — when the watering occurred; serialised as ISO 8601.
  /// [notes] — optional free-text note attached to every created log entry.
  ///
  /// Returns a [BulkLogResult] containing the created log entries.
  /// Rethrows all [ApiException]s.
  @override
  Future<BulkLogResult> bulkLog({
    required List<String> instanceIds,
    required DateTime occurredAt,
    String? notes,
  }) async {
    final resp = await _client.post('/api/v1/watering/bulk-log', body: {
      'instance_ids': instanceIds,
      'occurred_at': occurredAt.toIso8601String(),
      if (notes != null) 'notes': notes,
    });
    return BulkLogResult.fromJson(
        jsonDecode(resp.body) as Map<String, dynamic>);
  }
}
