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
import 'package:garden_app/screens/plant_detail/plant_detail_screen.dart';
import 'package:garden_app/screens/plant_detail/tabs/overview_tab.dart';

/// Scrolls the Overview list until "+ Add yours" (a lazily built item) is shown.
Future<void> _scrollToAddYours(WidgetTester tester) async {
  final scrollable = find
      .descendant(
          of: find.byType(OverviewTab), matching: find.byType(Scrollable))
      .first;
  await tester.scrollUntilVisible(find.text('+ Add yours'), 200,
      scrollable: scrollable);
  // The link may sit just under the pinned header; pull it into the middle.
  await tester.drag(scrollable, const Offset(0, 150));
  await tester.pumpAndSettle();
}

Widget _buildScreen(MockCareInstructionRepository careRepo) {
  return RepositoryProvider(
    plantRepository: MockPlantRepository(),
    actionLogRepository: MockActionLogRepository(),
    careInstructionRepository: careRepo,
    photoRepository: MockPhotoRepository(),
    dashboardRepository: MockDashboardRepository(),
    userRepository: MockUserRepository(),
    wateringRepository: MockWateringRepository(),
    child: const MaterialApp(
      home: PlantDetailScreen(plantInstanceId: 'plant-001'),
    ),
  );
}

void main() {
  testWidgets('"+ Add yours" opens the sheet; saving shows the new instruction',
      (tester) async {
    final careRepo = MockCareInstructionRepository();
    await tester.pumpWidget(_buildScreen(careRepo));
    await tester.pumpAndSettle();

    // Overview tab: the Care instructions section has an "+ Add yours" link.
    await _scrollToAddYours(tester);
    await tester.tap(find.text('+ Add yours'));
    await tester.pumpAndSettle();

    expect(find.text('Add a care instruction'), findsOneWidget);

    // Save is disabled until a title and text are entered.
    ElevatedButton saveButton() =>
        tester.widget<ElevatedButton>(find.byKey(const Key('care_save_button')));
    expect(saveButton().onPressed, isNull);

    await tester.enterText(
        find.byKey(const Key('care_title_field')), 'My own tip');
    await tester.enterText(
        find.byKey(const Key('care_body_field')), 'Mulch in autumn.');
    await tester.pump();
    expect(saveButton().onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('care_save_button')));
    await tester.pumpAndSettle();

    // Sheet closed, the instruction was saved, and the reloaded Overview tab
    // lists it (it is built lazily, so scroll down to it).
    expect(find.text('Add a care instruction'), findsNothing);
    final saved = await careRepo.getInstructionsForPlant('plant-001');
    expect(saved.any((i) => i.title == 'My own tip'), isTrue);
    await tester.scrollUntilVisible(
      find.text('My own tip'),
      200,
      scrollable: find
          .descendant(
              of: find.byType(OverviewTab), matching: find.byType(Scrollable))
          .first,
    );
    expect(find.text('My own tip'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the sheet without saving adds nothing', (tester) async {
    await tester.pumpWidget(_buildScreen(MockCareInstructionRepository()));
    await tester.pumpAndSettle();

    await _scrollToAddYours(tester);
    await tester.tap(find.text('+ Add yours'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(find.text('Add a care instruction'), findsNothing);
  });
}
