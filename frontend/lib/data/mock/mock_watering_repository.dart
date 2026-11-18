import '../../models/bulk_log_result.dart';
import '../../models/plant_instance.dart';
import '../../models/watering_due_plant.dart';
import '../../repositories/watering_repository.dart';

class MockWateringRepository implements WateringRepository {
  static final List<WateringDuePlant> _duePlants = [
    WateringDuePlant(
      instanceId: 'plant-001',
      nickname: 'Cherry Tomato',
      emoji: '🍅',
      gardenLocation: 'Raised Bed A',
      status: PlantStatus.needsAttention,
      statusLabel: 'Needs attention',
      nextWateringDate: DateTime.now().subtract(const Duration(days: 1)),
      daysOverdue: 1,
      wateredToday: false,
    ),
    WateringDuePlant(
      instanceId: 'plant-002',
      nickname: 'Basil',
      emoji: '🌿',
      gardenLocation: 'Herb Planter',
      status: PlantStatus.thriving,
      statusLabel: 'Thriving',
      nextWateringDate: DateTime.now(),
      daysOverdue: 0,
      wateredToday: false,
    ),
    WateringDuePlant(
      instanceId: 'plant-003',
      nickname: 'Courgette',
      emoji: '🥒',
      gardenLocation: 'Raised Bed B',
      status: PlantStatus.alert,
      statusLabel: 'Alert',
      nextWateringDate: DateTime.now().subtract(const Duration(days: 2)),
      daysOverdue: 2,
      wateredToday: false,
    ),
  ];

  @override
  Future<List<WateringDuePlant>> getDuePlants() async {
    return List.unmodifiable(_duePlants);
  }

  @override
  Future<BulkLogResult> bulkLog({
    required List<String> instanceIds,
    required DateTime occurredAt,
    String? notes,
  }) async {
    final created = instanceIds
        .map(
          (id) => BulkLogCreatedEntry(
            actionId: 'mock-bulk-${id.hashCode.abs()}',
            instanceId: id,
            actionType: 'watered',
            occurredAt: occurredAt,
          ),
        )
        .toList();
    return BulkLogResult(created: created);
  }
}
