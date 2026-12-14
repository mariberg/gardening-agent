import 'auth_notifier.dart';
import 'auth_service.dart';
import 'auth_state.dart';
import 'sign_up_service.dart';
import 'mock_token_store.dart';

/// In-memory [AuthService] implementation for use in unit and widget tests.
///
/// [signInErrorCode]: when `null`, sign-in succeeds and dummy tokens are stored.
/// When set to a Cognito error code string, sign-in fails with the mapped
/// error message (Requirements 2.4–2.7).
class MockAuthService implements AuthService, SignUpService {
  final AuthNotifier _notifier;
  final MockTokenStore _tokenStore;
  final String? signInErrorCode;

  MockAuthService({
    required AuthNotifier notifier,
    required MockTokenStore tokenStore,
    this.signInErrorCode,
  }) : _notifier = notifier,
       _tokenStore = tokenStore;

  @override
  Future<void> signIn(String email, String password) async {
    _notifier.setState(const AuthState.loading());
    await Future.delayed(Duration.zero); // simulate async

    if (signInErrorCode == null) {
      final now = DateTime.now().toUtc();
      await _tokenStore.writeTokens(
        idToken: 'mock_id_token',
        accessToken: 'mock_access_token',
        refreshToken: 'mock_refresh_token',
        accessTokenExpiry: now.add(const Duration(hours: 1)),
        refreshTokenExpiry: now.add(const Duration(days: 30)),
      );
      _notifier.setState(const AuthState.authenticated());
    } else {
      _notifier.setState(AuthState.error(_mapErrorCode(signInErrorCode!)));
    }
  }

  String _mapErrorCode(String code) => switch (code) {
    'NotAuthorizedException' ||
    'UserNotFoundException' => 'Incorrect email or password',
    'UserNotConfirmedException' =>
      'Account not confirmed. Please contact support.',
    _ => 'Sign-in failed. Please try again.',
  };

  @override
  Future<void> restoreSession() async {
    _notifier.setState(const AuthState.loading());
    final tokens = await _tokenStore.readTokens();
    if (tokens == null) {
      _notifier.setState(const AuthState.unauthenticated());
      return;
    }
    if (tokens.accessTokenExpiry.isAfter(DateTime.now().toUtc())) {
      _notifier.setState(const AuthState.authenticated());
    } else {
      await _tokenStore.deleteTokens();
      _notifier.setState(const AuthState.unauthenticated());
    }
  }

  @override
  Future<String> getValidIdToken() async {
    final tokens = await _tokenStore.readTokens();
    if (tokens == null) {
      _notifier.setState(const AuthState.unauthenticated());
      throw const AuthException('No session');
    }
    return tokens.idToken;
  }

  @override
  Future<void> signOut() async {
    await _tokenStore.deleteTokens();
    _notifier.setState(const AuthState.unauthenticated());
  }

  // --- SignUpService (in-memory, for tests) -------------------------------

  /// The code [confirmSignUp] accepts.
  static const validCode = '123456';

  /// Emails already registered; [signUp] rejects these.
  final Set<String> existingEmails = {};

  /// Emails that were signed up and confirmed.
  final Set<String> confirmedEmails = {};

  int resendCount = 0;

  @override
  Future<void> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    if (existingEmails.contains(email)) {
      throw const SignUpException(
        'An account with this email already exists.',
        code: 'UsernameExistsException',
      );
    }
    existingEmails.add(email);
  }

  @override
  Future<void> confirmSignUp({
    required String email,
    required String code,
  }) async {
    if (code.trim() != validCode) {
      throw const SignUpException(
        'That code is not right. Please try again.',
        code: 'CodeMismatchException',
      );
    }
    confirmedEmails.add(email);
  }

  @override
  Future<void> resendConfirmationCode(String email) async {
    resendCount++;
  }
}
