import 'dart:async';

import 'package:amazon_cognito_identity_dart_2/cognito.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import 'auth_notifier.dart';
import 'auth_service.dart';
import 'auth_state.dart';
import 'sign_up_service.dart';
import 'token_store.dart';

/// Returns `true` if [expiry] is within 5 minutes of [now] or has already passed.
///
/// Extracted as a top-level pure function so it can be tested independently
/// (Property 9, Requirement 4.1–4.2).
bool isRefreshRequired(DateTime expiry, DateTime now) =>
    expiry.difference(now) <= const Duration(minutes: 5);

/// Concrete [AuthService] implementation backed by AWS Cognito SRP
/// authentication ([amazon_cognito_identity_dart_2] package).
///
/// Pool ID and client ID are placeholder constants — replace them with real
/// values from the backend CloudFormation stack before shipping.
class CognitoAuthService implements AuthService, SignUpService {
  final AuthNotifier _notifier;
  final TokenStore _tokenStore;
  final CognitoUserPool _userPool;

  /// Single in-flight refresh completer (mutex). Non-null while a token
  /// refresh is in progress; all concurrent callers await its future.
  Completer<String>? _refreshCompleter;

  CognitoAuthService({
    required AuthNotifier notifier,
    required TokenStore tokenStore,
    CognitoUserPool? userPool,
  }) : _notifier = notifier,
       _tokenStore = tokenStore,
       _userPool =
           userPool ??
           CognitoUserPool(AppConfig.cognitoPoolId, AppConfig.cognitoClientId);

  // ---------------------------------------------------------------------------
  // Sign-in (Requirements 2.1–2.9, 9.3, 9.6)
  // ---------------------------------------------------------------------------

  @override
  Future<void> signIn(String email, String password) async {
    _notifier.setState(const AuthState.loading());
    try {
      await _doSignIn(email, password).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      _notifier.setState(
        const AuthState.error('Sign-in failed. Please try again.'),
      );
    } catch (e) {
      _notifier.setState(AuthState.error(_mapCognitoError(e)));
    }
  }

  Future<void> _doSignIn(String email, String password) async {
    final user = CognitoUser(email, _userPool);
    final authDetails = AuthenticationDetails(
      username: email,
      password: password,
    );

    final session = await user.authenticateUser(authDetails);

    // authenticateUser can return null for intermediate challenge flows.
    // Treat null as a sign-in failure with the generic message.
    if (session == null) {
      _notifier.setState(
        const AuthState.error('Sign-in failed. Please try again.'),
      );
      return;
    }

    final idToken = session.idToken.jwtToken!;
    final accessToken = session.accessToken.jwtToken!;
    final refreshToken = session.refreshToken!.token!;

    // Use getExpiration() which decodes the JWT `exp` claim (Unix seconds).
    final accessTokenExpiry = DateTime.fromMillisecondsSinceEpoch(
      session.accessToken.getExpiration() * 1000,
      isUtc: true,
    );

    // Cognito refresh tokens default to 30 days; there is no `exp` in the
    // refresh token JWT, so we approximate from now.
    final refreshTokenExpiry = DateTime.now().toUtc().add(
      const Duration(days: 30),
    );

    try {
      await _tokenStore.writeTokens(
        idToken: idToken,
        accessToken: accessToken,
        refreshToken: refreshToken,
        accessTokenExpiry: accessTokenExpiry,
        refreshTokenExpiry: refreshTokenExpiry,
      );
    } catch (_) {
      // SecureStorage unavailable (Requirement 9.6) — clean up and report.
      await _tokenStore.deleteTokens();
      _notifier.setState(
        const AuthState.error(
          'Unable to store credentials securely. Please try again.',
        ),
      );
      return;
    }

    _notifier.setState(const AuthState.authenticated());
  }

  // ---------------------------------------------------------------------------
  // Sign-up (self-service account creation)
  // ---------------------------------------------------------------------------

  @override
  Future<void> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    await _signUpCall(
      () => _userPool.signUp(
        email,
        password,
        userAttributes: [AttributeArg(name: 'name', value: name)],
      ),
    );
  }

  @override
  Future<void> confirmSignUp({
    required String email,
    required String code,
  }) async {
    await _signUpCall(
      () => CognitoUser(email, _userPool).confirmRegistration(code.trim()),
    );
  }

  @override
  Future<void> resendConfirmationCode(String email) async {
    await _signUpCall(
      () async => CognitoUser(email, _userPool).resendConfirmationCode(),
    );
  }

  /// Runs a Cognito sign-up call with a timeout and maps every failure to a
  /// [SignUpException] with a user-facing message.
  Future<void> _signUpCall(Future<dynamic> Function() call) async {
    try {
      await call().timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const SignUpException('This is taking too long. Please try again.');
    } on CognitoClientException catch (e) {
      throw SignUpException(_mapSignUpError(e.code), code: e.code);
    } catch (_) {
      throw const SignUpException('Something went wrong. Please try again.');
    }
  }

  String _mapSignUpError(String? code) => switch (code) {
    'UsernameExistsException' => 'An account with this email already exists.',
    'InvalidPasswordException' =>
      'Your password needs 8+ characters with upper and lower case '
          'letters, a number and a symbol.',
    'InvalidParameterException' => 'Please check your details and try again.',
    'CodeMismatchException' => 'That code is not right. Please try again.',
    'ExpiredCodeException' => 'That code has expired. Request a new one.',
    'NotAuthorizedException' =>
      'This account is already confirmed. Please sign in.',
    'LimitExceededException' ||
    'TooManyRequestsException' ||
    'TooManyFailedAttemptsException' =>
      'Too many attempts. Please wait a moment and try again.',
    'UserNotFoundException' =>
      'We could not find that account. Please create it again.',
    _ => 'Something went wrong. Please try again.',
  };

  // ---------------------------------------------------------------------------
  // Cognito error mapping (Requirements 2.4–2.7)
  // ---------------------------------------------------------------------------

  /// Maps a Cognito error code to a user-facing message.
  ///
  /// `NotAuthorizedException` and `UserNotFoundException` both surface as
  /// "Incorrect email or password" to avoid leaking whether the account
  /// exists (Req 2.4, 2.5). `UserNotConfirmedException` gets its own message
  /// (Req 2.6). All other errors produce the generic fallback (Req 2.7).
  String _mapCognitoError(dynamic error) {
    final code = error is CognitoClientException ? (error.code ?? '') : '';
    return switch (code) {
      'NotAuthorizedException' ||
      'UserNotFoundException' => 'Incorrect email or password',
      'UserNotConfirmedException' =>
        'Account not confirmed. Please contact support.',
      _ => 'Sign-in failed. Please try again.',
    };
  }

  // ---------------------------------------------------------------------------
  // Session restore (Requirements 3.1–3.5, 3.7, 3.8)
  // ---------------------------------------------------------------------------

  @override
  Future<void> restoreSession() async {
    _notifier.setState(const AuthState.loading());
    try {
      await _doRestoreSession().timeout(
        const Duration(seconds: 10),
        onTimeout: () async {
          await _tokenStore.deleteTokens();
          _notifier.setState(const AuthState.unauthenticated());
        },
      );
    } catch (_) {
      await _tokenStore.deleteTokens();
      _notifier.setState(const AuthState.unauthenticated());
    }
  }

  Future<void> _doRestoreSession() async {
    final tokens = await _tokenStore.readTokens();
    if (tokens == null) {
      // Requirement 3.5: no session stored
      _notifier.setState(const AuthState.unauthenticated());
      return;
    }

    final now = DateTime.now().toUtc();

    if (tokens.accessTokenExpiry.isAfter(now)) {
      // Requirement 3.2: access token still valid
      _notifier.setState(const AuthState.authenticated());
      return;
    }

    if (tokens.refreshTokenExpiry.isAfter(now)) {
      // Requirement 3.3: access token expired but refresh token valid
      await _doRefreshWithStoredToken(tokens);
      return;
    }

    // Both tokens expired (Requirement 3.4)
    await _tokenStore.deleteTokens();
    _notifier.setState(const AuthState.unauthenticated());
  }

  /// Performs a Cognito token refresh using the stored refresh token.
  ///
  /// On success, persists the new tokens and sets state to [AuthState.authenticated].
  /// On any failure (network error, rejected/expired refresh token), clears tokens
  /// and sets state to [AuthState.unauthenticated] (Requirements 3.4, 3.8).
  Future<void> _doRefreshWithStoredToken(StoredTokens tokens) async {
    try {
      final cognitoRefreshToken = CognitoRefreshToken(tokens.refreshToken);

      // Prefer the user cached by the Cognito SDK after the last sign-in.
      // Fall back to an anonymous CognitoUser whose username will be resolved
      // internally by refreshSession() from the pool's own storage.
      final cognitoUser =
          await _userPool.getCurrentUser() ?? CognitoUser('', _userPool);

      final session = await cognitoUser.refreshSession(cognitoRefreshToken);

      if (session == null) {
        await _tokenStore.deleteTokens();
        _notifier.setState(const AuthState.unauthenticated());
        return;
      }

      final newAccessToken = session.accessToken.jwtToken!;
      final newIdToken = session.idToken.jwtToken!;
      // Requirement 4.3: use new refresh token if Cognito rotated it.
      final newRefreshToken =
          session.refreshToken?.getToken() ?? tokens.refreshToken;
      final newAccessTokenExpiry = DateTime.fromMillisecondsSinceEpoch(
        session.accessToken.getExpiration() * 1000,
        isUtc: true,
      );

      await _tokenStore.writeTokens(
        idToken: newIdToken,
        accessToken: newAccessToken,
        refreshToken: newRefreshToken,
        accessTokenExpiry: newAccessTokenExpiry,
        refreshTokenExpiry: tokens.refreshTokenExpiry,
      );

      _notifier.setState(const AuthState.authenticated());
    } catch (_) {
      // Requirement 3.4 / 3.8: refresh failed for any reason
      await _tokenStore.deleteTokens();
      _notifier.setState(const AuthState.unauthenticated());
    }
  }

  // ---------------------------------------------------------------------------
  // Token refresh / getValidIdToken (Requirements 4.1–4.5)
  // ---------------------------------------------------------------------------

  @override
  Future<String> getValidIdToken() async {
    final tokens = await _tokenStore.readTokens();
    if (tokens == null) {
      _notifier.setState(const AuthState.unauthenticated());
      throw const AuthException('No session');
    }

    if (!isRefreshRequired(tokens.accessTokenExpiry, DateTime.now().toUtc())) {
      return tokens.idToken;
    }

    // Refresh needed — use mutex to coalesce concurrent callers (Req 4.5).
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }

    _refreshCompleter = Completer<String>();
    try {
      final cognitoRefreshToken = CognitoRefreshToken(tokens.refreshToken);
      final cognitoUser =
          await _userPool.getCurrentUser() ?? CognitoUser('', _userPool);
      final session = await cognitoUser.refreshSession(cognitoRefreshToken);

      if (session == null)
        throw const AuthException('Refresh failed: null session');

      final newAccessToken = session.accessToken.jwtToken!;
      final newIdToken = session.idToken.jwtToken!;
      final newRefreshToken =
          session.refreshToken?.getToken() ?? tokens.refreshToken;
      final newAccessTokenExpiry = DateTime.fromMillisecondsSinceEpoch(
        session.accessToken.getExpiration() * 1000,
        isUtc: true,
      );

      await _tokenStore.writeTokens(
        idToken: newIdToken,
        accessToken: newAccessToken,
        refreshToken: newRefreshToken,
        accessTokenExpiry: newAccessTokenExpiry,
        refreshTokenExpiry: tokens.refreshTokenExpiry,
      );

      _refreshCompleter!.complete(newIdToken);
      return newIdToken;
    } catch (e) {
      await _tokenStore.deleteTokens();
      _notifier.setState(const AuthState.unauthenticated());
      _refreshCompleter!.completeError(e);
      rethrow;
    } finally {
      _refreshCompleter = null;
    }
  }

  // ---------------------------------------------------------------------------
  // Sign-out (Requirements 7.1–7.4, 9.4, 9.5)
  // ---------------------------------------------------------------------------

  @override
  Future<void> signOut() async {
    // Step 1: Best-effort Cognito global sign-out (Requirements 7.1, 7.4)
    try {
      final cognitoUser = await _userPool.getCurrentUser();
      await cognitoUser?.globalSignOut();
    } catch (e) {
      // Requirement 7.4: failure does not prevent local cleanup
      debugPrint('[CognitoAuthService] globalSignOut failed (ignored): $e');
    }

    // Step 2: Delete tokens — failure must NOT set unauthenticated (Requirement 9.5)
    await _tokenStore.deleteTokens(); // rethrows if deletion fails

    // Step 3: Transition to unauthenticated (Requirement 7.3)
    _notifier.setState(const AuthState.unauthenticated());
  }
}
