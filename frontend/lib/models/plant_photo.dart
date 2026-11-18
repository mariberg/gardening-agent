import 'action_log_entry.dart';

class PlantPhoto {
  final String photoId;
  final String instanceId;
  final String? assetPath; // local mock path (nullable)
  final String? url; // CDN URL from API
  final String? s3Key; // S3 object key
  final ActionType actionTag;
  final DateTime takenAt;
  final bool hasAIAnalysis;
  final String? caption;

  const PlantPhoto({
    required this.photoId,
    required this.instanceId,
    this.assetPath,
    this.url,
    this.s3Key,
    required this.actionTag,
    required this.takenAt,
    this.hasAIAnalysis = false,
    this.caption,
  });

  /// Display logic: prefer [url], fall back to [assetPath].
  String? get displayPath => url ?? assetPath;

  factory PlantPhoto.fromJson(Map<String, dynamic> json) {
    return PlantPhoto(
      photoId: json['photo_id'] as String,
      instanceId: json['instance_id'] as String,
      assetPath: json['asset_path'] as String?,
      url: json['url'] as String?,
      s3Key: json['s3_key'] as String?,
      actionTag: _parseActionType(json['action_tag'] as String?),
      takenAt: DateTime.parse(json['taken_at'] as String),
      hasAIAnalysis: json['has_ai_analysis'] as bool? ?? false,
      caption: json['caption'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'photo_id': photoId,
      'instance_id': instanceId,
      if (assetPath != null) 'asset_path': assetPath,
      if (url != null) 'url': url,
      if (s3Key != null) 's3_key': s3Key,
      'action_tag': _actionTypeToString(actionTag),
      'taken_at': takenAt.toIso8601String(),
      'has_ai_analysis': hasAIAnalysis,
      if (caption != null) 'caption': caption,
    };
  }

  static ActionType _parseActionType(String? value) {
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
      default:
        return ActionType.other;
    }
  }

  static String _actionTypeToString(ActionType type) {
    switch (type) {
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
}
