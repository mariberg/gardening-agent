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
import 'package:garden_app/models/dashboard_summary.dart';
import 'package:garden_app/models/plant_instance.dart';
import 'package:garden_app/models/species.dart';
import 'package:garden_app/repositories/dashboard_repository.dart';
import 'package:garden_app/screens/home/dashboard_screen.dart';
import 'package:garden_app/services/session_service.dart';

class _FailingSpeciesPlantRepository extends MockPlantRepository {
  @override
  Future<List<Species>> getSpecies() async => throw Exception('boom');
}

/// Serves the same cached summary, flagged `refreshing` once told the garden
/// changed (as the backend does when a plant is saved).
class _CachedSummaryDashboardRepository implements DashboardRepository {
  bool refreshing = false;

  @override
  Future<DashboardSummary> getDashboardSummary() async => DashboardSummary(
        aiSummaryText: 'Three plants, all fine.',
        weatherChips: const [],
        generatedAt: DateTime.utc(2026, 12, 14, 8),
        refreshing: refreshing,
      );

  @override
  Future<void> triggerSessionOpen(String userLocation) async {}
}

/// A plant repository whose writes mark the dashboard summary as refreshing.
class _ChangingPlantRepository extends MockPlantRepository {
  _ChangingPlantRepository(this.dashboard);

  final _CachedSummaryDashboardRepository dashboard;

  @override
  Future<PlantInstance> createPlant({
    required String speciesId,
    required String nickname,
    String? emoji,
    String? gardenLocation,
    DateTime? plantedAt,
  }) {
    dashboard.refreshing = true;
    return super.createPlant(
      speciesId: speciesId,
      nickname: nickname,
      emoji: emoji,
      gardenLocation: gardenLocation,
      plantedAt: plantedAt,
    );
  }
}

Widget _buildApp(
  MockPlantRepository plantRepo, {
  DashboardRepository? dashboard,
}) {
  final dashboardRepo = dashboard ?? MockDashboardRepository();
  final userRepo = MockUserRepository();
  return RepositoryProvider(
    plantRepository: plantRepo,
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
  );
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const Key('add_plant_button')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('add_plant_button')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('"+ Add" opens the sheet; saving adds the plant to the list', (
    tester,
  ) async {
    final plantRepo = MockPlantRepository();
    await tester.pumpWidget(_buildApp(plantRepo));
    await _openSheet(tester);

    expect(find.text('Add a plant'), findsOneWidget);

    ElevatedButton saveButton() => tester.widget<ElevatedButton>(
      find.byKey(const Key('add_plant_save_button')),
    );
    expect(saveButton().onPressed, isNull); // no species or nickname yet

    // Choose a species from the dropdown.
    await tester.tap(find.byKey(const Key('species_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rose').last);
    await tester.pumpAndSettle();
    expect(saveButton().onPressed, isNull); // still no nickname

    await tester.enterText(
      find.byKey(const Key('plant_nickname_field')),
      'Rosie Jr',
    );
    await tester.pump();
    expect(saveButton().onPressed, isNotNull);

    final before = (await plantRepo.getAllPlants()).length;
    await tester.tap(find.byKey(const Key('add_plant_save_button')));
    await tester.pumpAndSettle();

    expect(find.text('Add a plant'), findsNothing);
    final plants = await plantRepo.getAllPlants();
    expect(plants.length, before + 1);
    expect(plants.last.nickname, 'Rosie Jr');
    expect(plants.last.speciesId, 'plant#rose');
    expect(find.text('Plants (${before + 1})'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the sheet adds nothing', (tester) async {
    final plantRepo = MockPlantRepository();
    await tester.pumpWidget(_buildApp(plantRepo));
    await _openSheet(tester);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(find.text('Add a plant'), findsNothing);
    expect((await plantRepo.getAllPlants()).length, 3);
  });

  testWidgets('shows an error if the species list cannot be loaded', (
    tester,
  ) async {
    await tester.pumpWidget(_buildApp(_FailingSpeciesPlantRepository()));
    await _openSheet(tester);

    expect(find.byKey(const Key('species_error')), findsOneWidget);
    expect(
      tester
          .widget<ElevatedButton>(
            find.byKey(const Key('add_plant_save_button')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets(
      'adding a plant shows "Updating" while the backend refreshes the summary',
      (tester) async {
    final dashboard = _CachedSummaryDashboardRepository();
    await tester.pumpWidget(
        _buildApp(_ChangingPlantRepository(dashboard), dashboard: dashboard));
    await _openSheet(tester);
    expect(find.byKey(const Key('ai_summary_refreshing')), findsNothing);

    await tester.tap(find.byKey(const Key('species_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rose').last);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('plant_nickname_field')), 'Rosie Jr');
    await tester.pump();
    await tester.tap(find.byKey(const Key('add_plant_save_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // The old summary stays up, flagged as updating.
    expect(find.text('Three plants, all fine.'), findsOneWidget);
    expect(find.byKey(const Key('ai_summary_refreshing')), findsOneWidget);

    // Let the polling give up so no timer is left running.
    await tester.pumpWidget(const SizedBox());
  });
}
