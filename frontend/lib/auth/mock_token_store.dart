import 'token_store.dart';

/// In-memory [TokenStore] implementation for use in unit tests.
///
/// [throwOnWrite]: when `true`, [writeTokens] throws a [StateError] to
/// simulate SecureStorage unavailability (Requirement 9.6).
class MockTokenStore implements TokenStore {
  StoredTokens? _stored;
  final bool throwOnWrite;

  MockTokenStore({this.throwOnWrite = false});

  @override
  Future<void> writeTokens({
    required String idToken,
    required String accessToken,
    required String refreshToken,
    required DateTime accessTokenExpiry,
    required DateTime refreshTokenExpiry,
  }) async {
    if (throwOnWrite) {
      throw StateError('SecureStorage unavailable (simulated)');
    }
    _stored = StoredTokens(
      idToken: idToken,
      accessToken: accessToken,
      refreshToken: refreshToken,
      accessTokenExpiry: accessTokenExpiry,
      refreshTokenExpiry: refreshTokenExpiry,
    );
  }

  @override
  Future<StoredTokens?> readTokens() async => _stored;

  @override
  Future<void> deleteTokens() async => _stored = null;
}
