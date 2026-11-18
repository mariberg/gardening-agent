import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'token_store.dart';

/// [FlutterSecureStorage]-backed implementation of [TokenStore].
///
/// All five token fields are stored under fixed key constants and written
/// atomically: if any individual write fails, [deleteTokens] is called and
/// the error is re-thrown so no partial state is left behind (Requirements 9.1–9.3, 9.6).
///
/// Expiry timestamps are serialised as ISO-8601 strings and parsed back to
/// [DateTime] on read.
class SecureTokenStore implements TokenStore {
  static const _idTokenKey = 'auth.id_token';
  static const _accessTokenKey = 'auth.access_token';
  static const _refreshTokenKey = 'auth.refresh_token';
  static const _accessTokenExpiryKey = 'auth.access_token_expiry';
  static const _refreshTokenExpiryKey = 'auth.refresh_token_expiry';

  final FlutterSecureStorage _storage;

  SecureTokenStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  /// Writes all five token fields to secure storage.
  ///
  /// If any write throws, [deleteTokens] is called to avoid partial state,
  /// and the original error is re-thrown.
  @override
  Future<void> writeTokens({
    required String idToken,
    required String accessToken,
    required String refreshToken,
    required DateTime accessTokenExpiry,
    required DateTime refreshTokenExpiry,
  }) async {
    try {
      await _storage.write(key: _idTokenKey, value: idToken);
      await _storage.write(key: _accessTokenKey, value: accessToken);
      await _storage.write(key: _refreshTokenKey, value: refreshToken);
      await _storage.write(
        key: _accessTokenExpiryKey,
        value: accessTokenExpiry.toIso8601String(),
      );
      await _storage.write(
        key: _refreshTokenExpiryKey,
        value: refreshTokenExpiry.toIso8601String(),
      );
    } catch (e) {
      await deleteTokens();
      rethrow;
    }
  }

  /// Reads all stored tokens.
  ///
  /// Returns `null` if any of the five keys is absent (i.e. no active session).
  /// Expiry timestamps are parsed from their ISO-8601 string representations.
  @override
  Future<StoredTokens?> readTokens() async {
    final idToken = await _storage.read(key: _idTokenKey);
    final accessToken = await _storage.read(key: _accessTokenKey);
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    final accessTokenExpiryStr =
        await _storage.read(key: _accessTokenExpiryKey);
    final refreshTokenExpiryStr =
        await _storage.read(key: _refreshTokenExpiryKey);

    if (idToken == null ||
        accessToken == null ||
        refreshToken == null ||
        accessTokenExpiryStr == null ||
        refreshTokenExpiryStr == null) {
      return null;
    }

    return StoredTokens(
      idToken: idToken,
      accessToken: accessToken,
      refreshToken: refreshToken,
      accessTokenExpiry: DateTime.parse(accessTokenExpiryStr),
      refreshTokenExpiry: DateTime.parse(refreshTokenExpiryStr),
    );
  }

  /// Deletes all five token keys from secure storage.
  ///
  /// Errors from individual deletes are silently swallowed so that a failure
  /// on one key does not prevent the remaining keys from being cleared.
  @override
  Future<void> deleteTokens() async {
    await Future.wait([
      _storage.delete(key: _idTokenKey).catchError((_) {}),
      _storage.delete(key: _accessTokenKey).catchError((_) {}),
      _storage.delete(key: _refreshTokenKey).catchError((_) {}),
      _storage.delete(key: _accessTokenExpiryKey).catchError((_) {}),
      _storage.delete(key: _refreshTokenExpiryKey).catchError((_) {}),
    ]);
  }
}
