import '../network/api_client.dart';

enum ActionType {
  watered,
  pruned,
  fertilised,
  issueFound,
  repotted,
  other;

  /// Converts to the snake_case string used by the API.
  String toJson() {
    switch (this) {
      case ActionType.watered:
        return 'watered';
      case ActionType.pruned:
        return 'pruned';
      case ActionType.fertilised:
        return 'fertilised';
      case ActionType.issueFound:
        return 'issue_found';
      case ActionType.repotted:
        return 'repotted';
      case ActionType.other:
        return 'other';
    }
  }

  /// Parses a snake_case string from the API into an [ActionType].
  ///
  /// Throws [ApiException] with `error: 'parse_error'` on unknown values.
  static ActionType fromJson(String value) {
    switch (value) {
      case 'watered':
        return ActionType.watered;
      case 'pruned':
        return ActionType.pruned;
      case 'fertilised':
        return ActionType.fertilised;
      case 'issue_found':
        return ActionType.issueFound;
      case 'repotted':
        return ActionType.repotted;
      case 'other':
        return ActionType.other;
      default:
        throw ApiException.synthetic(
          0,
          'parse_error',
          'Unexpected type while parsing ActionLogEntry: unknown action_type "$value"',
        );
    }
  }
}

enum Severity {
  mild,
  moderate,
  severe;

  /// Converts to the snake_case string used by the API.
  String toJson() {
    switch (this) {
      case Severity.mild:
        return 'mild';
      case Severity.moderate:
        return 'moderate';
      case Severity.severe:
        return 'severe';
    }
  }

  /// Parses a string from the API into a [Severity].
  ///
  /// Throws [ApiException] with `error: 'parse_error'` on unknown values.
  static Severity fromJson(String value) {
    switch (value) {
      case 'mild':
        return Severity.mild;
      case 'moderate':
        return Severity.moderate;
      case 'severe':
        return Severity.severe;
      default:
        throw ApiException.synthetic(
          0,
          'parse_error',
          'Unexpected type while parsing ActionLogEntry: unknown severity "$value"',
        );
    }
  }
}

enum LoggedBy {
  user,
  agent;

  /// Converts to the snake_case string used by the API.
  String toJson() {
    switch (this) {
      case LoggedBy.user:
        return 'user';
      case LoggedBy.agent:
        return 'agent';
    }
  }

  /// Parses a string from the API into a [LoggedBy].
  ///
  /// Throws [ApiException] with `error: 'parse_error'` on unknown values.
  static LoggedBy fromJson(String value) {
    switch (value) {
      case 'user':
        return LoggedBy.user;
      case 'agent':
        return LoggedBy.agent;
      default:
        throw ApiException.synthetic(
          0,
          'parse_error',
          'Unexpected type while parsing ActionLogEntry: unknown logged_by "$value"',
        );
    }
  }
}

class ActionLogEntry {
  final String actionId;
  final String instanceId;
  final ActionType actionType;
  final String? title;
  final String? notes;
  final Severity? severity;
  final LoggedBy loggedBy;
  final List<String> imageRefs;
  final DateTime occurredAt;
  final bool isDraft;

  const ActionLogEntry({
    required this.actionId,
    required this.instanceId,
    required this.actionType,
    this.title,
    this.notes,
    this.severity,
    required this.loggedBy,
    this.imageRefs = const [],
    required this.occurredAt,
    this.isDraft = false,
  });

  /// Parses an [ActionLogEntry] from a JSON map received from the API.
  ///
  /// All enum fields (`action_type`, `logged_by`, `severity`) are converted
  /// from their snake_case string representations. Nullable fields are handled
  /// gracefully. Throws [ApiException] with `error: 'parse_error'` on any
  /// type mismatch or format error.
  ///
  /// Requirements 13.1, 20.3, 20.4
  factory ActionLogEntry.fromJson(Map<String, dynamic> json) {
    try {
      final actionTypeRaw = json['action_type'] as String;
      final loggedByRaw = json['logged_by'] as String;
      final severityRaw = json['severity'] as String?;
      final occurredAtRaw = json['occurred_at'] as String;

      final imageRefsRaw = json['image_refs'];
      final List<String> imageRefs;
      if (imageRefsRaw == null) {
        imageRefs = const [];
      } else {
        imageRefs = (imageRefsRaw as List<dynamic>)
            .map((e) => e as String)
            .toList();
      }

      return ActionLogEntry(
        actionId: json['action_id'] as String,
        instanceId: json['instance_id'] as String,
        actionType: ActionType.fromJson(actionTypeRaw),
        title: json['title'] as String?,
        notes: json['notes'] as String?,
        severity: severityRaw != null ? Severity.fromJson(severityRaw) : null,
        loggedBy: LoggedBy.fromJson(loggedByRaw),
        imageRefs: imageRefs,
        occurredAt: DateTime.parse(occurredAtRaw),
        isDraft: json['is_draft'] as bool,
      );
    } on ApiException {
      rethrow;
    } on TypeError catch (e) {
      throw ApiException.synthetic(
        0,
        'parse_error',
        'Unexpected type while parsing ActionLogEntry: $e',
      );
    } on FormatException catch (e) {
      throw ApiException.synthetic(
        0,
        'parse_error',
        'Unexpected type while parsing ActionLogEntry: $e',
      );
    }
  }

  /// Serialises this entry to a JSON map using snake_case keys, matching
  /// the API request/response format.
  ///
  /// Requirements 20.3
  Map<String, dynamic> toJson() {
    return {
      'action_id': actionId,
      'instance_id': instanceId,
      'action_type': actionType.toJson(),
      if (title != null) 'title': title,
      'notes': notes,
      'severity': severity?.toJson(),
      'logged_by': loggedBy.toJson(),
      'image_refs': imageRefs,
      'occurred_at': occurredAt.toIso8601String(),
      'is_draft': isDraft,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ActionLogEntry) return false;
    if (imageRefs.length != other.imageRefs.length) return false;
    for (var i = 0; i < imageRefs.length; i++) {
      if (imageRefs[i] != other.imageRefs[i]) return false;
    }
    return actionId == other.actionId &&
        instanceId == other.instanceId &&
        actionType == other.actionType &&
        title == other.title &&
        notes == other.notes &&
        severity == other.severity &&
        loggedBy == other.loggedBy &&
        occurredAt == other.occurredAt &&
        isDraft == other.isDraft;
  }

  @override
  int get hashCode => Object.hash(
        actionId,
        instanceId,
        actionType,
        title,
        notes,
        severity,
        loggedBy,
        Object.hashAll(imageRefs),
        occurredAt,
        isDraft,
      );
}
