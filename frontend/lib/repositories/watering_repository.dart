import '../models/watering_due_plant.dart';
import '../models/bulk_log_result.dart';

abstract class WateringRepository {
  /// GET /api/v1/watering/due
  Future<List<WateringDuePlant>> getDuePlants();

  /// POST /api/v1/watering/bulk-log
  Future<BulkLogResult> bulkLog({
    required List<String> instanceIds,
    required DateTime occurredAt,
    String? notes,
  });
}
