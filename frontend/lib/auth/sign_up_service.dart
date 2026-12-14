/// Self-service account creation against the Cognito user pool.
///
/// Kept separate from [AuthService] so existing [AuthService] implementations
/// and test stubs don't have to change. [CognitoAuthService] implements both.
abstract class SignUpService {
  /// Creates an unconfirmed account. Cognito emails a confirmation code to
  /// [email]. Throws [SignUpException] on failure.
  Future<void> signUp({
    required String name,
    required String email,
    required String password,
  });

  /// Confirms the account with the emailed [code]. Throws [SignUpException].
  Future<void> confirmSignUp({required String email, required String code});

  /// Emails a new confirmation code to [email]. Throws [SignUpException].
  Future<void> resendConfirmationCode(String email);
}

/// A sign-up failure with a message that is safe to show to the user.
class SignUpException implements Exception {
  final String message;

  /// The Cognito error code (e.g. `UsernameExistsException`), when known.
  final String? code;

  const SignUpException(this.message, {this.code});

  /// True when the email is already registered. The account may still be
  /// unconfirmed, in which case the user can enter their code instead.
  bool get isUsernameTaken => code == 'UsernameExistsException';

  @override
  String toString() => 'SignUpException($code): $message';
}
