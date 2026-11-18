import '../network/api_client.dart';
import 'plant_instance.dart';

class WateringDuePlant {
  final String instanceId;
  final String nickname;
  final String emoji;
  final String gardenLocation;
  final PlantStatus status;
  final String statusLabel;
  final DateTime? nextWateringDate;
  final int daysOverdue; // 0 = due today, >0 = overdue
  final bool wateredToday;

  const WateringDuePlant({
    required this.instanceId,
    required this.nickname,
    required this.emoji,
    required this.gardenLocation,
    required this.status,
    required this.statusLabel,
    this.nextWateringDate,
    required this.daysOverdue,
    required this.wateredToday,
  });

  /// Parses a [WateringDuePlant] from a JSON map returned by the API.
  ///
  /// Throws [ApiException] with `error: 'parse_error'` on type mismatch.
  factory WateringDuePlant.fromJson(Map<String, dynamic> json) {
    try {
      final instanceId = json['instance_id'] as String;
      final nickname = json['nickname'] as String;
      final emoji = json['emoji'] as String;
      final gardenLocation = json['garden_location'] as String;
      final statusStr = json['status'] as String;
      final status = PlantStatusJson.fromJsonValue(statusStr);
      final statusLabel = json['status_label'] as String;
      final nextWateringDateRaw = json['next_watering_date'] as String?;
      final nextWateringDate =
          nextWateringDateRaw != null ? DateTime.parse(nextWateringDateRaw) : null;
      final daysOverdue = json['days_overdue'] as int;
      final wateredToday = json['watered_today'] as bool;

      return WateringDuePlant(
        instanceId: instanceId,
        nickname: nickname,
        emoji: emoji,
        gardenLocation: gardenLocation,
        status: status,
        statusLabel: statusLabel,
        nextWateringDate: nextWateringDate,
        daysOverdue: daysOverdue,
        wateredToday: wateredToday,
      );
    } on ApiException {
      rethrow;
    } on TypeError catch (e) {
      throw ApiException.synthetic(
          0, 'parse_error', 'Unexpected type while parsing WateringDuePlant: $e');
    } on FormatException catch (e) {
      throw ApiException.synthetic(
          0, 'parse_error', 'Unexpected format while parsing WateringDuePlant: $e');
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! WateringDuePlant) return false;
    return instanceId == other.instanceId &&
        nickname == other.nickname &&
        emoji == other.emoji &&
        gardenLocation == other.gardenLocation &&
        status == other.status &&
        statusLabel == other.statusLabel &&
        nextWateringDate == other.nextWateringDate &&
        daysOverdue == other.daysOverdue &&
        wateredToday == other.wateredToday;
  }

  @override
  int get hashCode => Object.hash(
        instanceId,
        nickname,
        emoji,
        gardenLocation,
        status,
        statusLabel,
        nextWateringDate,
        daysOverdue,
        wateredToday,
      );
}
