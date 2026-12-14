import '../network/api_client.dart';

enum PlantStatus { thriving, needsAttention, alert }

/// Extension to convert [PlantStatus] to/from its snake_case string value.
extension PlantStatusJson on PlantStatus {
  static const _toJson = {
    PlantStatus.thriving: 'thriving',
    PlantStatus.needsAttention: 'needs_attention',
    PlantStatus.alert: 'alert',
  };

  static const _fromJsonMap = {
    'thriving': PlantStatus.thriving,
    'needs_attention': PlantStatus.needsAttention,
    'alert': PlantStatus.alert,
  };

  String toJsonValue() => _toJson[this]!;

  static PlantStatus fromJsonValue(String value) {
    final status = _fromJsonMap[value];
    if (status == null) {
      throw ApiException.synthetic(
        0,
        'parse_error',
        'Unexpected value for field status: $value',
      );
    }
    return status;
  }
}

class PlantInstance {
  final String instanceId;
  final String speciesId;
  final String nickname;
  final String emoji;
  final String gardenLocation;
  final DateTime plantedAt;
  final PlantStatus status;
  final String statusLabel;
  final DateTime? nextWateringDate;
  final String sunRequirement;
  final String speciesCommonName;
  final String speciesLatinName;
  final String? aiInsightText;
  final DateTime updatedAt;

  const PlantInstance({
    required this.instanceId,
    required this.speciesId,
    required this.nickname,
    required this.emoji,
    required this.gardenLocation,
    required this.plantedAt,
    required this.status,
    required this.statusLabel,
    this.nextWateringDate,
    required this.sunRequirement,
    required this.speciesCommonName,
    required this.speciesLatinName,
    this.aiInsightText,
    required this.updatedAt,
  });

  /// Parses a [PlantInstance] from a JSON map returned by the API.
  ///
  /// All fields are mapped from snake_case keys. Throws [ApiException] with
  /// `error: 'parse_error'` if any field has an unexpected type (Requirement 20.4).
  factory PlantInstance.fromJson(Map<String, dynamic> json) {
    try {
      final instanceId = json['instance_id'] as String;
      final speciesId = json['species_id'] as String;
      final nickname = json['nickname'] as String;
      // emoji and garden_location are optional when a plant is created, so the
      // API can return null for them.
      final emoji = json['emoji'] as String? ?? '🌱';
      final gardenLocation = json['garden_location'] as String? ?? '';
      final plantedAt = DateTime.parse(
        (json['planted_at'] ?? json['planted_date']) as String,
      );
      final statusStr = json['status'] as String;
      final status = PlantStatusJson.fromJsonValue(statusStr);
      final statusLabel = json['status_label'] as String;
      final nextWateringDateRaw = json['next_watering_date'] as String?;
      final nextWateringDate = nextWateringDateRaw != null
          ? DateTime.parse(nextWateringDateRaw)
          : null;
      final sunRequirement = json['sun_requirement'] as String;
      final speciesCommonName =
          (json['species_common_name'] ?? json['species_name']) as String;
      final speciesLatinName = json['species_latin_name'] as String;
      final aiInsightText = json['ai_insight_text'] as String?;
      final updatedAt = DateTime.parse(json['updated_at'] as String);

      return PlantInstance(
        instanceId: instanceId,
        speciesId: speciesId,
        nickname: nickname,
        emoji: emoji,
        gardenLocation: gardenLocation,
        plantedAt: plantedAt,
        status: status,
        statusLabel: statusLabel,
        nextWateringDate: nextWateringDate,
        sunRequirement: sunRequirement,
        speciesCommonName: speciesCommonName,
        speciesLatinName: speciesLatinName,
        aiInsightText: aiInsightText,
        updatedAt: updatedAt,
      );
    } on ApiException {
      rethrow;
    } on TypeError catch (e) {
      throw ApiException.synthetic(
        0,
        'parse_error',
        'Unexpected type while parsing PlantInstance: $e',
      );
    } on FormatException catch (e) {
      throw ApiException.synthetic(
        0,
        'parse_error',
        'Unexpected format while parsing PlantInstance: $e',
      );
    }
  }

  /// Serialises this [PlantInstance] to a JSON map with snake_case keys.
  Map<String, dynamic> toJson() => {
    'instance_id': instanceId,
    'species_id': speciesId,
    'nickname': nickname,
    'emoji': emoji,
    'garden_location': gardenLocation,
    'planted_at': plantedAt.toIso8601String(),
    'status': status.toJsonValue(),
    'status_label': statusLabel,
    'next_watering_date': nextWateringDate?.toIso8601String(),
    'sun_requirement': sunRequirement,
    'species_common_name': speciesCommonName,
    'species_latin_name': speciesLatinName,
    'ai_insight_text': aiInsightText,
    'updated_at': updatedAt.toIso8601String(),
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! PlantInstance) return false;
    return instanceId == other.instanceId &&
        speciesId == other.speciesId &&
        nickname == other.nickname &&
        emoji == other.emoji &&
        gardenLocation == other.gardenLocation &&
        plantedAt == other.plantedAt &&
        status == other.status &&
        statusLabel == other.statusLabel &&
        nextWateringDate == other.nextWateringDate &&
        sunRequirement == other.sunRequirement &&
        speciesCommonName == other.speciesCommonName &&
        speciesLatinName == other.speciesLatinName &&
        aiInsightText == other.aiInsightText &&
        updatedAt == other.updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    instanceId,
    speciesId,
    nickname,
    emoji,
    gardenLocation,
    plantedAt,
    status,
    statusLabel,
    nextWateringDate,
    sunRequirement,
    speciesCommonName,
    speciesLatinName,
    aiInsightText,
    updatedAt,
  );
}
