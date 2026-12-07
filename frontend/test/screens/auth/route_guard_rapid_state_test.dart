import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/auth/auth_notifier.dart';
import 'package:garden_app/auth/auth_provider.dart';
import 'package:garden_app/auth/auth_state.dart';
import 'package:garden_app/auth/mock_auth_service.dart';
import 'package:garden_app/auth/mock_token_store.dart';
import 'package:garden_app/data/mock/mock_dashboard_repository.dart';
import 'package:garden_app/data/mock/mock_user_repository.dart';
import 'package:garden_app/screens/auth/route_guard.dart';
import 'package:garden_app/services/session_service.dart';

void main() {
  testWidgets('rapid loading/login flips do not duplicate GlobalKey', (tester) async {
    final n = AuthNotifier();
    final svc = MockAuthService(notifier: n, tokenStore: MockTokenStore());
    final session = SessionService(
        dashboardRepo: MockDashboardRepository(), userRepo: MockUserRepository());
    await tester.pumpWidget(AuthProvider(
      notifier: n,
      authService: svc,
      child: MaterialApp(home: RouteGuard(sessionService: session)),
    ));
    n.setState(const AuthState.unauthenticated());
    await tester.pump(const Duration(milliseconds: 400));
    n.setState(const AuthState.loading());
    await tester.pump(const Duration(milliseconds: 50));
    n.setState(const AuthState.error('Sign-in failed. Please try again.'));
    await tester.pump(const Duration(milliseconds: 50));
    n.setState(const AuthState.loading());
    await tester.pump(const Duration(milliseconds: 50));
    n.setState(const AuthState.unauthenticated());
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
  });
}
