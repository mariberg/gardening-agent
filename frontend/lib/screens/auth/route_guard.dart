import 'package:flutter/material.dart';
import '../../auth/auth_provider.dart';
import '../../auth/auth_state.dart';
import '../../services/session_service.dart';
import 'login_screen.dart';
import 'splash_loading_screen.dart';
import '../home/app_shell.dart';

/// Root widget that switches between [SplashLoadingScreen], [LoginScreen], and
/// [AppShell] based on the current [AuthStatus].
///
/// Switches screens immediately, without an [AnimatedSwitcher]. A fading-out
/// copy of a screen plus a fresh copy of the same screen (for example
/// loading -> login -> loading -> login during a failed sign-in or a 401
/// sign-out) produced duplicate-key errors, including the login form's
/// GlobalKey. Each child keeps a stable [ValueKey] so the same screen is
/// updated rather than rebuilt (Requirements 6.4, 6.6).
class RouteGuard extends StatelessWidget {
  const RouteGuard({super.key, required this.sessionService});

  final SessionService sessionService;

  @override
  Widget build(BuildContext context) {
    final authNotifier = AuthProvider.of(context);
    final status = authNotifier.state.status;

    return switch (status) {
      AuthStatus.loading => const SplashLoadingScreen(key: ValueKey('splash')),
      AuthStatus.unauthenticated ||
      AuthStatus.error =>
        const LoginScreen(key: ValueKey('login')),
      AuthStatus.authenticated => AppShell(
          key: const ValueKey('shell'),
          sessionService: sessionService,
        ),
    };
  }
}
