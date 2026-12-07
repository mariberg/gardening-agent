/// Widget test: the dashboard renders its empty/"being prepared" state when
/// the summary has no text, chips or `generated_at`.
///
/// **Validates: Requirements 13.4**
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:garden_app/data/mock/mock_action_log_repository.dart';
import 'package:garden_app/data/mock/mock_care_instruction_repository.dart';
import 'package:garden_app/data/mock/mock_photo_repository.dart';
import 'package:garden_app/data/mock/mock_plant_repository.dart';
import 'package:garden_app/data/mock/mock_user_repository.dart';
import 'package:garden_app/data/mock/mock_watering_repository.dart';
import 'package:garden_app/data/repository_provider.dart';
import 'package:garden_app/models/dashboard_summary.dart';
import 'package:garden_app/repositories/dashboard_repository.dart';
import 'package:garden_app/screens/home/dashboard_screen.dart';
import 'package:garden_app/services/session_service.dart';

/// Returns the backend's "nothing generated yet" payload.
class _EmptyDashboardRepository implements DashboardRepository {
  @override
  Future<DashboardSummary> getDashboardSummary() async =>
      DashboardSummary.fromJson({
        'ai_summary_text': null,
        'weather_chips': [],
        'generated_at': null,
      });

  @override
  Future<void> triggerSessionOpen(String userLocation) async {}
}

void main() {
  testWidgets('renders the empty state without throwing', (tester) async {
    final dashboardRepo = _EmptyDashboardRepository();
    final userRepo = MockUserRepository();

    await tester.pumpWidget(RepositoryProvider(
      plantRepository: MockPlantRepository(),
      actionLogRepository: MockActionLogRepository(),
      careInstructionRepository: MockCareInstructionRepository(),
      photoRepository: MockPhotoRepository(),
      dashboardRepository: dashboardRepo,
      userRepository: userRepo,
      wateringRepository: MockWateringRepository(),
      child: MaterialApp(
        home: Scaffold(
          body: DashboardScreen(
            sessionService: SessionService(
              dashboardRepo: dashboardRepo,
              userRepo: userRepo,
            ),
          ),
        ),
      ),
    ));
    // Let plants and the dashboard summary load (avoid pumpAndSettle: the
    // cubit schedules a 5s poll timer while the summary is empty).
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.takeException(), isNull);
    expect(find.text('YOUR GARDEN'), findsOneWidget);
    expect(find.text('Your garden summary is being prepared'), findsOneWidget);

    // Dispose the tree so the cubit cancels its pending poll timer.
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
