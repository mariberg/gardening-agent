/// Build-time configuration injected via --dart-define flags.
///
/// Pass values when running or building:
///   flutter run --dart-define-from-file=.env
///   flutter build apk --dart-define-from-file=.env
///
/// See .env.example for required keys.
class AppConfig {
  const AppConfig._();

  static const cognitoPoolId = String.fromEnvironment('COGNITO_POOL_ID');
  static const cognitoClientId = String.fromEnvironment('COGNITO_CLIENT_ID');
  static const apiGatewayUrl = String.fromEnvironment('API_GATEWAY_URL');

  /// Call this early in main() to catch missing config at startup.
  static void validate() {
    assert(cognitoPoolId.isNotEmpty,
        'COGNITO_POOL_ID is not set. Run with: flutter run --dart-define-from-file=.env');
    assert(cognitoClientId.isNotEmpty,
        'COGNITO_CLIENT_ID is not set. Run with: flutter run --dart-define-from-file=.env');
    assert(apiGatewayUrl.isNotEmpty,
        'API_GATEWAY_URL must be set in .env');
  }
}
