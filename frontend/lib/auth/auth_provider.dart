import 'package:flutter/widgets.dart';
import 'auth_notifier.dart';
import 'auth_service.dart';
import 'sign_up_service.dart';

/// Distributes [AuthNotifier] and [AuthService] through the widget tree.
///
/// Place this above [MaterialApp] so that both auth state and the auth service
/// are available to every widget in the tree (RouteGuard, LoginScreen,
/// ProfileScreen, etc.).
///
/// ```dart
/// AuthProvider(
///   notifier: authNotifier,
///   authService: cognitoAuthService,
///   child: MaterialApp(home: RouteGuard()),
/// )
/// ```
class AuthProvider extends InheritedNotifier<AuthNotifier> {
  final AuthService _authService;

  const AuthProvider({
    super.key,
    required AuthNotifier notifier,
    required AuthService authService,
    required super.child,
  }) : _authService = authService,
       super(notifier: notifier);

  /// Returns the [AuthNotifier] from the nearest [AuthProvider] ancestor.
  ///
  /// Registers a dependency so the calling widget rebuilds whenever the
  /// notifier changes state.
  static AuthNotifier of(BuildContext context) {
    final provider = context.dependOnInheritedWidgetOfExactType<AuthProvider>();
    assert(provider != null, 'No AuthProvider found in context');
    return provider!.notifier!;
  }

  /// Returns the [AuthService] from the nearest [AuthProvider] ancestor.
  ///
  /// Does not register a rebuild dependency — [AuthService] is stateless and
  /// does not change over the lifetime of the app.
  static AuthService serviceOf(BuildContext context) {
    final provider = context.dependOnInheritedWidgetOfExactType<AuthProvider>();
    assert(provider != null, 'No AuthProvider found in context');
    return provider!._authService;
  }

  /// Returns the [SignUpService] if the configured [AuthService] supports
  /// self-service sign-up, otherwise null (the login screen then hides the
  /// "Create account" link).
  static SignUpService? signUpServiceOf(BuildContext context) {
    final service = serviceOf(context);
    return service is SignUpService ? service as SignUpService : null;
  }
}
