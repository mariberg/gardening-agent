import '../network/api_client.dart';

class DiagnosisCard {
  final String conditionName;
  final double confidence;
  final String analysisText;
  final List<String> actions;

  const DiagnosisCard({
    required this.conditionName,
    required this.confidence,
    required this.analysisText,
    required this.actions,
  });

  /// Parses a [DiagnosisCard] from a JSON map returned by the API.
  ///
  /// Maps `condition_name`, `confidence`, `analysis_text`, `actions` from
  /// snake_case keys. Throws [ApiException] with `error: 'parse_error'` on
  /// type mismatch.
  factory DiagnosisCard.fromJson(Map<String, dynamic> json) {
    try {
      final actionsList = json['actions'] as List<dynamic>;
      return DiagnosisCard(
        conditionName: json['condition_name'] as String,
        confidence: (json['confidence'] as num).toDouble(),
        analysisText: json['analysis_text'] as String,
        actions: actionsList.map((e) => e as String).toList(),
      );
    } on ApiException {
      rethrow;
    } on TypeError catch (e) {
      throw ApiException.synthetic(
          0, 'parse_error', 'Unexpected type while parsing DiagnosisCard: $e');
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DiagnosisCard) return false;
    if (conditionName != other.conditionName) return false;
    if (confidence != other.confidence) return false;
    if (analysisText != other.analysisText) return false;
    if (actions.length != other.actions.length) return false;
    for (var i = 0; i < actions.length; i++) {
      if (actions[i] != other.actions[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        conditionName,
        confidence,
        analysisText,
        Object.hashAll(actions),
      );
}

class ChatResponse {
  final String reply;
  final DiagnosisCard? diagnosisCard;

  const ChatResponse({
    required this.reply,
    this.diagnosisCard,
  });

  /// Parses a [ChatResponse] from a JSON map returned by the API.
  ///
  /// Maps `reply` and nullable `diagnosis_card` from snake_case keys.
  /// Throws [ApiException] with `error: 'parse_error'` on type mismatch.
  factory ChatResponse.fromJson(Map<String, dynamic> json) {
    try {
      final diagnosisCardRaw = json['diagnosis_card'];
      return ChatResponse(
        reply: json['reply'] as String,
        diagnosisCard: diagnosisCardRaw != null
            ? DiagnosisCard.fromJson(diagnosisCardRaw as Map<String, dynamic>)
            : null,
      );
    } on ApiException {
      rethrow;
    } on TypeError catch (e) {
      throw ApiException.synthetic(
          0, 'parse_error', 'Unexpected type while parsing ChatResponse: $e');
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ChatResponse) return false;
    return reply == other.reply && diagnosisCard == other.diagnosisCard;
  }

  @override
  int get hashCode => Object.hash(reply, diagnosisCard);
}
