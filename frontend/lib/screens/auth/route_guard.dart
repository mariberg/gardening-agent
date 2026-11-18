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
/// Uses [AnimatedSwitcher] with a 300 ms duration so transitions are smooth.
/// Each child carries a stable [ValueKey] to prevent [AnimatedSwitcher] from
/// re-animating when the same screen is rebuilt with identical state
/// (Requirements 6.4, 6.6).
class RouteGuard extends StatelessWidget {
  const RouteGuard({super.key, required this.sessionService});

  final SessionService sessionService;

  @override
  Widget build(BuildContext context) {
    final authNotifier = AuthProvider.of(context);
    final status = authNotifier.state.status;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: switch (status) {
        AuthStatus.loading =>
          const SplashLoadingScreen(key: ValueKey('splash')),
        AuthStatus.unauthenticated ||
        AuthStatus.error =>
          const LoginScreen(key: ValueKey('login')),
        AuthStatus.authenticated => AppShell(
            key: const ValueKey('shell'),
            sessionService: sessionService,
          ),
      },
    );
  }
}
