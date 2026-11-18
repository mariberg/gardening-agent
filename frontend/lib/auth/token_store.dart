/// Abstract interface for secure token persistence.
///
/// Implementations write to platform secure storage (iOS Keychain / Android Keystore).
/// All five token fields are written and deleted atomically.
abstract class TokenStore {
  /// Writes all five token fields to secure storage.
  ///
  /// Implementations MUST write all fields atomically. If any individual write
  /// fails, [deleteTokens] MUST be called and the error re-thrown.
  Future<void> writeTokens({
    required String idToken,
    required String accessToken,
    required String refreshToken,
    required DateTime accessTokenExpiry,
    required DateTime refreshTokenExpiry,
  });

  /// Reads all stored tokens. Returns `null` if no session exists.
  Future<StoredTokens?> readTokens();

  /// Deletes all stored token fields from secure storage.
  Future<void> deleteTokens();
}

/// Immutable value class holding the five persisted Cognito token fields.
///
/// Expiry timestamps are stored as [DateTime] values parsed from the JWT `exp`
/// claim immediately after sign-in or refresh, so callers do not need to
/// re-parse the JWT on every access.
class StoredTokens {
  final String idToken;
  final String accessToken;
  final String refreshToken;

  /// UTC expiry time of the access token (from JWT `exp` claim).
  final DateTime accessTokenExpiry;

  /// UTC expiry time of the refresh token (typically 30 days from issuance).
  final DateTime refreshTokenExpiry;

  const StoredTokens({
    required this.idToken,
    required this.accessToken,
    required this.refreshToken,
    required this.accessTokenExpiry,
    required this.refreshTokenExpiry,
  });
}
