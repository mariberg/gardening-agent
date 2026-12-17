/// Regression test: the tabs live in an IndexedStack and load once, so a plant
/// added on Home used to be missing from Plants and Water until the app was
/// restarted. Selecting a tab must now reload it.
library;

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
import 'package:garden_app/models/plant_instance.dart';
import 'package:garden_app/screens/home/app_shell.dart';
import 'package:garden_app/services/session_service.dart';

/// A garden that starts empty and gains a plant "added on another tab".
class _GrowingGarden extends MockPlantRepository {
  final List<PlantInstance> _list = [];

  void addPlant() => _list.add(
    PlantInstance(
      instanceId: 'new-1',
      speciesId: 'plant#rose',
      nickname: 'Rosie',
      emoji: '🌹',
      gardenLocation: '',
      plantedAt: DateTime(2025, 6, 1),
      status: PlantStatus.thriving,
      statusLabel: 'Thriving',
      // Due today, so it also belongs on the Water tab.
      nextWateringDate: DateTime.now(),
      sunRequirement: 'Full sun',
      speciesCommonName: 'Rose',
      speciesLatinName: 'Rosa',
      updatedAt: DateTime(2025, 6, 1),
    ),
  );

  @override
  Future<List<PlantInstance>> getAllPlants() async => List.of(_list);
}

void main() {
  testWidgets('Plants and Water show a plant added after the app started', (
    tester,
  ) async {
    final plants = _GrowingGarden();
    final dashboard = MockDashboardRepository();
    final user = MockUserRepository();

    await tester.pumpWidget(
      RepositoryProvider(
        plantRepository: plants,
        actionLogRepository: MockActionLogRepository(),
        careInstructionRepository: MockCareInstructionRepository(),
        photoRepository: MockPhotoRepository(),
        dashboardRepository: dashboard,
        userRepository: user,
        wateringRepository: MockWateringRepository(),
        child: MaterialApp(
          home: AppShell(
            sessionService: SessionService(
              dashboardRepo: dashboard,
              userRepo: user,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Both tabs loaded at start-up, while the garden was still empty.
    await tester.tap(find.text('Plants'));
    await tester.pumpAndSettle();
    expect(find.text('Rosie'), findsNothing);

    // A plant is added (as the Home tab's "add" button would do).
    plants.addPlant();

    // Re-selecting the tabs picks it up without a restart.
    await tester.tap(find.text('Water'));
    await tester.pumpAndSettle();
    expect(find.text('All caught up! 🌱'), findsNothing);
    expect(find.text('Rosie'), findsOneWidget);

    await tester.tap(find.text('Plants'));
    await tester.pumpAndSettle();
    expect(find.text('Rosie'), findsOneWidget);

    // Home was built before the plant existed too; coming back reloads it (it
    // also re-checks whether the AI summary needs refreshing).
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Rosie'), findsOneWidget);
  });
}
