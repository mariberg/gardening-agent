import '../network/api_client.dart';

class PresignResponse {
  final String uploadUrl;
  final String s3Key;
  final DateTime expiresAt;

  const PresignResponse({
    required this.uploadUrl,
    required this.s3Key,
    required this.expiresAt,
  });

  /// Parses a [PresignResponse] from a JSON map returned by the API.
  ///
  /// Maps `upload_url`, `s3_key`, `expires_at` from snake_case keys.
  /// Throws [ApiException] with `error: 'parse_error'` on type mismatch.
  factory PresignResponse.fromJson(Map<String, dynamic> json) {
    try {
      return PresignResponse(
        uploadUrl: json['upload_url'] as String,
        s3Key: json['s3_key'] as String,
        expiresAt: DateTime.parse(json['expires_at'] as String),
      );
    } on ApiException {
      rethrow;
    } on TypeError catch (e) {
      throw ApiException.synthetic(
          0, 'parse_error', 'Unexpected type while parsing PresignResponse: $e');
    } on FormatException catch (e) {
      throw ApiException.synthetic(
          0, 'parse_error', 'Unexpected format while parsing PresignResponse: $e');
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! PresignResponse) return false;
    return uploadUrl == other.uploadUrl &&
        s3Key == other.s3Key &&
        expiresAt == other.expiresAt;
  }

  @override
  int get hashCode => Object.hash(uploadUrl, s3Key, expiresAt);
}
