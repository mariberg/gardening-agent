enum SourceType { rhs, forum, book, other }

class CareInstruction {
  final String instructionId;
  final String speciesId;
  final String title;
  final String body;
  final SourceType sourceType;
  final String? sourceUrl;
  final bool aiVerified;
  final double? aiConfidence;
  final String? submittedByLabel;

  const CareInstruction({
    required this.instructionId,
    required this.speciesId,
    required this.title,
    required this.body,
    required this.sourceType,
    this.sourceUrl,
    this.aiVerified = false,
    this.aiConfidence,
    this.submittedByLabel,
  });

  factory CareInstruction.fromJson(Map<String, dynamic> json) {
    final sourceTypeStr = json['source_type'] as String? ?? 'other';
    final sourceType = SourceType.values.firstWhere(
      (e) => e.name == sourceTypeStr,
      orElse: () => SourceType.other,
    );
    return CareInstruction(
      instructionId: json['instruction_id'] as String,
      speciesId: json['species_id'] as String? ?? '',
      title: json['title'] as String,
      body: json['body'] as String,
      sourceType: sourceType,
      sourceUrl: json['source_url'] as String?,
      aiVerified: json['ai_verified'] as bool? ?? false,
      aiConfidence: (json['ai_confidence'] as num?)?.toDouble(),
      submittedByLabel: json['submitted_by_label'] as String?,
    );
  }
}
