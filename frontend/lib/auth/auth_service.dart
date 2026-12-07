/// Abstract interface for all AWS Cognito authentication operations.
///
/// Implementations handle SRP sign-in, session restoration, token refresh,
/// global sign-out, and on-demand access token retrieval.
abstract class AuthService {
  /// Called once on app launch.
  ///
  /// Reads tokens from [TokenStore], refreshes if the access token is expired
  /// (but the refresh token is still valid), and updates [AuthNotifier]
  /// accordingly. Wrapped in a 10-second timeout; on timeout, all tokens are
  /// cleared and state is set to `unauthenticated`.
  Future<void> restoreSession();

  /// Signs in with [email] and [password] against the Cognito User Pool.
  ///
  /// Transitions through `loading` → `authenticated` on success, or
  /// `loading` → `error` on failure. Error messages are mapped from Cognito
  /// error codes (see [AuthException]).
  Future<void> signIn(String email, String password);

  /// Globally signs out the current user from all devices.
  ///
  /// Calls the Cognito global sign-out endpoint (best-effort; failures are
  /// logged but do not prevent local cleanup), then deletes all tokens from
  /// [TokenStore] and sets state to `unauthenticated`.
  Future<void> signOut();

  /// Returns a valid Cognito **ID token**, refreshing automatically if needed.
  ///
  /// The backend's API Gateway uses a `COGNITO_USER_POOLS` authorizer without
  /// OAuth scopes, which accepts only ID tokens (an access token is rejected
  /// with 401). The ID token also carries the `sub` claim the backend uses to
  /// resolve the caller's garden.
  ///
  /// Performs a token refresh when the stored access token will expire within
  /// 5 minutes or has already expired. Uses a [Completer]-based mutex so that
  /// concurrent calls result in exactly one in-flight refresh request.
  ///
  /// Throws [AuthException] if no valid token can be obtained (e.g. no session
  /// exists or the refresh token is expired/invalid).
  Future<String> getValidIdToken();
}

/// Exception thrown by [AuthService] when an authentication operation fails
/// in a way that prevents a valid access token from being returned.
class AuthException implements Exception {
  final String message;

  const AuthException(this.message);

  @override
  String toString() => 'AuthException: $message';
}
