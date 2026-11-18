enum AuthStatus { loading, authenticated, unauthenticated, error }

class AuthState {
  final AuthStatus status;
  final String? errorMessage;

  const AuthState({required this.status, this.errorMessage});

  const AuthState.loading()
      : status = AuthStatus.loading,
        errorMessage = null;

  const AuthState.authenticated()
      : status = AuthStatus.authenticated,
        errorMessage = null;

  const AuthState.unauthenticated()
      : status = AuthStatus.unauthenticated,
        errorMessage = null;

  const AuthState.error(String message)
      : status = AuthStatus.error,
        errorMessage = message;

  @override
  bool operator ==(Object other) =>
      other is AuthState &&
      other.status == status &&
      other.errorMessage == errorMessage;

  @override
  int get hashCode => Object.hash(status, errorMessage);
}
