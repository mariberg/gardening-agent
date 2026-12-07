import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/data/mock/mock_action_log_repository.dart';
import 'package:garden_app/data/mock/mock_care_instruction_repository.dart';
import 'package:garden_app/data/mock/mock_dashboard_repository.dart';
import 'package:garden_app/data/mock/mock_photo_repository.dart';
import 'package:garden_app/data/mock/mock_plant_repository.dart';
import 'package:garden_app/data/mock/mock_user_repository.dart';
import 'package:garden_app/data/mock/mock_watering_repository.dart';
import 'package:garden_app/data/repository_provider.dart';
import 'package:garden_app/models/action_log_entry.dart';
import 'package:garden_app/screens/plant_detail/plant_detail_screen.dart';
import 'package:garden_app/screens/plant_detail/widgets/log_action_sheet.dart';

/// Counts how many times the overview tab (recent logs) was loaded.
class _CountingActionLogRepository extends MockActionLogRepository {
  int recentLogsCalls = 0;

  @override
  Future<List<ActionLogEntry>> getRecentLogs(String instanceId,
      {int limit = 5}) {
    recentLogsCalls++;
    return super.getRecentLogs(instanceId, limit: limit);
  }
}

void main() {
  testWidgets('adding a log reloads the plant detail tabs', (tester) async {
    final logRepo = _CountingActionLogRepository();

    await tester.pumpWidget(RepositoryProvider(
      plantRepository: MockPlantRepository(),
      actionLogRepository: logRepo,
      careInstructionRepository: MockCareInstructionRepository(),
      photoRepository: MockPhotoRepository(),
      dashboardRepository: MockDashboardRepository(),
      userRepository: MockUserRepository(),
      wateringRepository: MockWateringRepository(),
      child: const MaterialApp(
        home: PlantDetailScreen(plantInstanceId: 'plant-001'),
      ),
    ));
    await tester.pumpAndSettle();
    final before = logRepo.recentLogsCalls;
    expect(before, greaterThan(0));

    // Open the sheet from the FAB, choose "Watered" and submit.
    await tester.tap(find.widgetWithText(FloatingActionButton, '+ Log action'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(LogActionSheet), matching: find.text('Watered')));
    await tester.pump();
    await tester.ensureVisible(find.text('Log watered'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log watered'));
    await tester.pumpAndSettle();

    expect(logRepo.recentLogsCalls, greaterThan(before));
    expect(tester.takeException(), isNull);
  });
}
