class ProgressionComparison {
  final String previousPhotoId;
  final String? previousAssetPath;
  final DateTime previousDate;
  final String? currentAssetPath;
  final DateTime currentDate;
  final String description;
  final String? previousUrl;
  final String? currentUrl;

  const ProgressionComparison({
    required this.previousPhotoId,
    this.previousAssetPath,
    required this.previousDate,
    this.currentAssetPath,
    required this.currentDate,
    required this.description,
    this.previousUrl,
    this.currentUrl,
  });

  factory ProgressionComparison.fromJson(Map<String, dynamic> json) {
    return ProgressionComparison(
      previousPhotoId: json['previous_photo_id'] as String,
      previousAssetPath: json['previous_asset_path'] as String?,
      previousDate: DateTime.parse(json['previous_date'] as String),
      currentAssetPath: json['current_asset_path'] as String?,
      currentDate: DateTime.parse(json['current_date'] as String),
      description: json['description'] as String,
      previousUrl: json['previous_url'] as String?,
      currentUrl: json['current_url'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'previous_photo_id': previousPhotoId,
        if (previousAssetPath != null) 'previous_asset_path': previousAssetPath,
        'previous_date': previousDate.toIso8601String(),
        if (currentAssetPath != null) 'current_asset_path': currentAssetPath,
        'current_date': currentDate.toIso8601String(),
        'description': description,
        if (previousUrl != null) 'previous_url': previousUrl,
        if (currentUrl != null) 'current_url': currentUrl,
      };
}

class AIAnalysis {
  final String photoId;
  final String conditionName;
  final double confidence;
  final String analysisText;
  final ProgressionComparison? progression;

  const AIAnalysis({
    required this.photoId,
    required this.conditionName,
    required this.confidence,
    required this.analysisText,
    this.progression,
  });

  factory AIAnalysis.fromJson(Map<String, dynamic> json) {
    return AIAnalysis(
      photoId: json['photo_id'] as String,
      conditionName: json['condition_name'] as String,
      confidence: (json['confidence'] as num).toDouble(),
      analysisText: json['analysis_text'] as String,
      progression: json['progression'] != null
          ? ProgressionComparison.fromJson(
              json['progression'] as Map<String, dynamic>)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'photo_id': photoId,
        'condition_name': conditionName,
        'confidence': confidence,
        'analysis_text': analysisText,
        if (progression != null) 'progression': progression!.toJson(),
      };
}
