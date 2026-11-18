import '../network/api_client.dart';

class BulkLogCreatedEntry {
  final String actionId;
  final String instanceId;
  final String actionType;
  final DateTime occurredAt;

  const BulkLogCreatedEntry({
    required this.actionId,
    required this.instanceId,
    required this.actionType,
    required this.occurredAt,
  });

  /// Parses a [BulkLogCreatedEntry] from a JSON map returned by the API.
  ///
  /// Throws [ApiException] with `error: 'parse_error'` on type mismatch.
  factory BulkLogCreatedEntry.fromJson(Map<String, dynamic> json) {
    try {
      return BulkLogCreatedEntry(
        actionId: json['action_id'] as String,
        instanceId: json['instance_id'] as String,
        actionType: json['action_type'] as String,
        occurredAt: DateTime.parse(json['occurred_at'] as String),
      );
    } on ApiException {
      rethrow;
    } on TypeError catch (e) {
      throw ApiException.synthetic(
          0, 'parse_error', 'Unexpected type while parsing BulkLogCreatedEntry: $e');
    } on FormatException catch (e) {
      throw ApiException.synthetic(
          0, 'parse_error', 'Unexpected format while parsing BulkLogCreatedEntry: $e');
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! BulkLogCreatedEntry) return false;
    return actionId == other.actionId &&
        instanceId == other.instanceId &&
        actionType == other.actionType &&
        occurredAt == other.occurredAt;
  }

  @override
  int get hashCode => Object.hash(actionId, instanceId, actionType, occurredAt);
}

class BulkLogResult {
  final List<BulkLogCreatedEntry> created;

  const BulkLogResult({required this.created});

  /// Parses a [BulkLogResult] from a JSON map returned by the API.
  ///
  /// Throws [ApiException] with `error: 'parse_error'` on type mismatch.
  factory BulkLogResult.fromJson(Map<String, dynamic> json) {
    try {
      final createdList = json['created'] as List<dynamic>;
      return BulkLogResult(
        created: createdList
            .map((e) => BulkLogCreatedEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
    } on ApiException {
      rethrow;
    } on TypeError catch (e) {
      throw ApiException.synthetic(
          0, 'parse_error', 'Unexpected type while parsing BulkLogResult: $e');
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! BulkLogResult) return false;
    if (created.length != other.created.length) return false;
    for (var i = 0; i < created.length; i++) {
      if (created[i] != other.created[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(created);
}
