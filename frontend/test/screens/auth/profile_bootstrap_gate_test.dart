import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/auth/pending_location_store.dart';
import 'package:garden_app/data/mock/mock_action_log_repository.dart';
import 'package:garden_app/data/mock/mock_care_instruction_repository.dart';
import 'package:garden_app/data/mock/mock_dashboard_repository.dart';
import 'package:garden_app/data/mock/mock_photo_repository.dart';
import 'package:garden_app/data/mock/mock_plant_repository.dart';
import 'package:garden_app/data/mock/mock_user_repository.dart';
import 'package:garden_app/data/mock/mock_watering_repository.dart';
import 'package:garden_app/data/repository_provider.dart';
import 'package:garden_app/models/garden_location.dart';
import 'package:garden_app/models/user_profile.dart';
import 'package:garden_app/screens/auth/profile_bootstrap_gate.dart';

class _CountingUserRepository extends MockUserRepository {
  int calls = 0;
  int failuresLeft;

  _CountingUserRepository({this.failuresLeft = 0});

  @override
  Future<UserProfile> ensureProfile() async {
    calls++;
    if (failuresLeft > 0) {
      failuresLeft--;
      throw Exception('boom');
    }
    return super.ensureProfile();
  }
}

const _london = GardenLocation(
    latitude: 51.5, longitude: -0.12, label: 'London, England, United Kingdom');

/// A freshly provisioned account: signed up as Nina, no location yet.
class _NewAccountRepository extends MockUserRepository {
  final List<GardenLocation> sent = [];
  bool failUpdate = false;
  String location = '';

  UserProfile get _profile => UserProfile(
        userId: 'u-1',
        name: 'Nina',
        email: 'nina@example.com',
        location: location,
        createdAt: DateTime(2025),
      );

  @override
  Future<UserProfile> ensureProfile() async => _profile;

  @override
  Future<UserProfile> updateLocation(GardenLocation l) async {
    if (failUpdate) throw Exception('offline');
    sent.add(l);
    location = l.label;
    return _profile;
  }
}

Widget _build(MockUserRepository userRepo, {PendingLocationStore? store}) =>
    RepositoryProvider(
      plantRepository: MockPlantRepository(),
      actionLogRepository: MockActionLogRepository(),
      careInstructionRepository: MockCareInstructionRepository(),
      photoRepository: MockPhotoRepository(),
      dashboardRepository: MockDashboardRepository(),
      userRepository: userRepo,
      wateringRepository: MockWateringRepository(),
      child: MaterialApp(
        home: ProfileBootstrapGate(
          pendingLocationStore: store ?? MemoryPendingLocationStore(),
          child: const Text('app content'),
        ),
      ),
    );

void main() {
  testWidgets('shows a spinner, provisions once, then shows the app',
      (tester) async {
    final repo = _CountingUserRepository();
    await tester.pumpWidget(_build(repo));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('app content'), findsNothing);

    await tester.pumpAndSettle();

    expect(repo.calls, 1);
    expect(find.text('app content'), findsOneWidget);
  });

  testWidgets('a failure shows an error and Retry tries again',
      (tester) async {
    final repo = _CountingUserRepository(failuresLeft: 1);
    await tester.pumpWidget(_build(repo));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('bootstrap_error')), findsOneWidget);
    expect(find.text('app content'), findsNothing);

    await tester.tap(find.byKey(const Key('bootstrap_retry_button')));
    await tester.pumpAndSettle();

    expect(repo.calls, 2);
    expect(find.text('app content'), findsOneWidget);
  });

  testWidgets('sends the location chosen at sign-up, then clears it',
      (tester) async {
    final repo = _NewAccountRepository();
    final store = MemoryPendingLocationStore();
    await store.save('Nina@Example.com', _london);

    await tester.pumpWidget(_build(repo, store: store));
    await tester.pumpAndSettle();

    expect(repo.sent, [_london]);
    expect(await store.read('nina@example.com'), isNull);
    expect(find.text('app content'), findsOneWidget);
  });

  testWidgets('does nothing when no location is waiting', (tester) async {
    final repo = _NewAccountRepository();
    await tester.pumpWidget(_build(repo));
    await tester.pumpAndSettle();

    expect(repo.sent, isEmpty);
    expect(find.text('app content'), findsOneWidget);
  });

  testWidgets('never overwrites a location the garden already has',
      (tester) async {
    final repo = _NewAccountRepository()..location = 'Leeds, England';
    final store = MemoryPendingLocationStore();
    await store.save('nina@example.com', _london);

    await tester.pumpWidget(_build(repo, store: store));
    await tester.pumpAndSettle();

    expect(repo.sent, isEmpty);
    expect(await store.read('nina@example.com'), isNull);
  });

  testWidgets('a failed location update does not block the app and is retried',
      (tester) async {
    final repo = _NewAccountRepository()..failUpdate = true;
    final store = MemoryPendingLocationStore();
    await store.save('nina@example.com', _london);

    await tester.pumpWidget(_build(repo, store: store));
    await tester.pumpAndSettle();

    expect(find.text('app content'), findsOneWidget);
    // Still stored, so the next sign-in tries again.
    expect(await store.read('nina@example.com'), _london);
  });
}
