import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/auth/auth_notifier.dart';
import 'package:garden_app/auth/auth_provider.dart';
import 'package:garden_app/auth/auth_state.dart';
import 'package:garden_app/auth/mock_auth_service.dart';
import 'package:garden_app/auth/mock_token_store.dart';
import 'package:garden_app/data/mock/mock_action_log_repository.dart';
import 'package:garden_app/data/mock/mock_care_instruction_repository.dart';
import 'package:garden_app/data/mock/mock_dashboard_repository.dart';
import 'package:garden_app/data/mock/mock_photo_repository.dart';
import 'package:garden_app/data/mock/mock_plant_repository.dart';
import 'package:garden_app/data/mock/mock_user_repository.dart';
import 'package:garden_app/data/mock/mock_watering_repository.dart';
import 'package:garden_app/data/repository_provider.dart';
import 'package:garden_app/screens/home/app_shell.dart';
import 'package:garden_app/services/session_service.dart';

void main() {
  testWidgets('App launches into AppShell with Home tab selected',
      (WidgetTester tester) async {
    // AuthProvider is wired in main() — tests must supply it explicitly.
    final authNotifier = AuthNotifier();
    final tokenStore = MockTokenStore();
    final authService = MockAuthService(
      notifier: authNotifier,
      tokenStore: tokenStore,
    );

    // Seed authenticated state so RouteGuard shows AppShell immediately.
    authNotifier.setState(const AuthState.authenticated());

    final mockDashboardRepo = MockDashboardRepository();
    final mockUserRepo = MockUserRepository();
    final sessionService = SessionService(
      dashboardRepo: mockDashboardRepo,
      userRepo: mockUserRepo,
    );

    await tester.pumpWidget(
      AuthProvider(
        notifier: authNotifier,
        authService: authService,
        child: RepositoryProvider(
          plantRepository: MockPlantRepository(),
          actionLogRepository: MockActionLogRepository(),
          careInstructionRepository: MockCareInstructionRepository(),
          photoRepository: MockPhotoRepository(),
          dashboardRepository: mockDashboardRepo,
          userRepository: mockUserRepo,
          wateringRepository: MockWateringRepository(),
          child: MaterialApp(
            home: AppShell(sessionService: sessionService),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify AppShell is rendered
    expect(find.byType(AppShell), findsOneWidget);

    // Verify bottom navigation bar with all four tabs
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Water'), findsOneWidget);
    expect(find.text('Plants'), findsAtLeast(1));
    expect(find.text('Profile'), findsOneWidget);

    // Verify dashboard content is displayed (plant cards from mock data)
    expect(find.text('YOUR GARDEN'), findsOneWidget);
  });
}
