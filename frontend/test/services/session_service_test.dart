/// Property-Based Tests — SessionService session-open firing behaviour
///
/// **Property 8: Session-open fires exactly once per session**
/// **Validates: Requirements 7.5**
///
/// For ANY sequence of [SessionService.triggerIfNeeded] calls within a
/// single session, [DashboardRepository.triggerSessionOpen] is called
/// exactly once. After [SessionService.reset], the next sequence fires
/// exactly once again.
library;

import 'package:glados/glados.dart';
import 'package:garden_app/services/session_service.dart';
import 'package:garden_app/repositories/dashboard_repository.dart';
import 'package:garden_app/repositories/user_repository.dart';
import 'package:garden_app/models/dashboard_summary.dart';
import 'package:garden_app/models/user_profile.dart';
import 'package:garden_app/models/garden_location.dart';
import 'package:garden_app/models/garden_statistics.dart';

// ---------------------------------------------------------------------------
// Fake DashboardRepository — counts triggerSessionOpen calls
// ---------------------------------------------------------------------------

class _FakeDashboardRepository implements DashboardRepository {
  int sessionOpenCallCount = 0;

  @override
  Future<void> triggerSessionOpen(String userLocation) async {
    sessionOpenCallCount++;
  }

  @override
  Future<DashboardSummary> getDashboardSummary() async {
    throw UnimplementedError('not used in these tests');
  }
}

// ---------------------------------------------------------------------------
// Stub UserRepository — always returns a fixed profile quickly
// ---------------------------------------------------------------------------

class _StubUserRepository implements UserRepository {
  static final _fixedProfile = UserProfile(
    userId: 'user-1',
    name: 'Test User',
    email: 'test@example.com',
    location: 'London, UK',
    createdAt: DateTime(2024),
  );

  @override
  Future<UserProfile> getUserProfile() async => _fixedProfile;

  @override
  Future<UserProfile> ensureProfile() async => _fixedProfile;

  @override
  Future<GardenStatistics> getGardenStatistics() async {
    throw UnimplementedError('not used in these tests');
  }

  @override
  Future<UserProfile> updateUserProfile(Map<String, String> fields) async {
    throw UnimplementedError('not used in these tests');
  }
  @override
  Future<UserProfile> updateLocation(GardenLocation location) async {
    throw UnimplementedError('not used in these tests');
  }

  @override
  Future<void> signOut() async {}
}

// ---------------------------------------------------------------------------
// Generator — positive integers (N ≥ 1), capped at 20 to keep tests fast
// ---------------------------------------------------------------------------

/// Generates integers in [1, 20] — representative range for N call counts.
final _nGen = any.intInRange(1, 21);

// ---------------------------------------------------------------------------
// Helper — builds a fresh SessionService with a fresh fake dashboard repo
// ---------------------------------------------------------------------------

({SessionService session, _FakeDashboardRepository dashboard}) _buildService() {
  final dashboard = _FakeDashboardRepository();
  final session = SessionService(
    dashboardRepo: dashboard,
    userRepo: _StubUserRepository(),
  );
  return (session: session, dashboard: dashboard);
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  // -------------------------------------------------------------------------
  // Property 8-A: Calling triggerIfNeeded N times fires session-open once
  // -------------------------------------------------------------------------
  group('Property 8: Session-open fires exactly once per session', () {
    Glados<int>(_nGen).test(
      'P8-A — triggerIfNeeded called N times fires triggerSessionOpen exactly once',
      (n) async {
        final (:session, :dashboard) = _buildService();

        // Call triggerIfNeeded N times sequentially
        for (var i = 0; i < n; i++) {
          await session.triggerIfNeeded();
        }

        expect(
          dashboard.sessionOpenCallCount,
          equals(1),
          reason:
              'triggerSessionOpen should be called exactly once regardless of '
              'how many times triggerIfNeeded is called (n=$n).',
        );
      },
    );

    // -------------------------------------------------------------------------
    // Property 8-B: After reset(), the next N calls fire session-open once more
    // -------------------------------------------------------------------------
    Glados<int>(_nGen).test(
      'P8-B — after reset(), N more calls fire triggerSessionOpen exactly once more',
      (n) async {
        final (:session, :dashboard) = _buildService();

        // First session: N calls → exactly 1 trigger
        for (var i = 0; i < n; i++) {
          await session.triggerIfNeeded();
        }
        expect(dashboard.sessionOpenCallCount, equals(1),
            reason: 'First session should fire once (n=$n).');

        // Reset starts a new session
        session.reset();

        // Second session: N more calls → exactly 1 more trigger (2 total)
        for (var i = 0; i < n; i++) {
          await session.triggerIfNeeded();
        }
        expect(
          dashboard.sessionOpenCallCount,
          equals(2),
          reason:
              'After reset, triggerSessionOpen should fire exactly once more, '
              'for a total of 2 (n=$n).',
        );
      },
    );

    // -------------------------------------------------------------------------
    // Property 8-C: Concurrent calls still fire exactly once (race safety)
    // -------------------------------------------------------------------------
    Glados<int>(_nGen).test(
      'P8-C — concurrent triggerIfNeeded calls fire triggerSessionOpen exactly once',
      (n) async {
        final (:session, :dashboard) = _buildService();

        // Fire N calls concurrently
        await Future.wait(
          List.generate(n, (_) => session.triggerIfNeeded()),
        );

        expect(
          dashboard.sessionOpenCallCount,
          equals(1),
          reason:
              'Concurrent triggerIfNeeded calls should still fire '
              'triggerSessionOpen exactly once (n=$n).',
        );
      },
    );

    // -------------------------------------------------------------------------
    // Property 8-D: Concurrent calls after reset() fire exactly once more
    // -------------------------------------------------------------------------
    Glados<int>(_nGen).test(
      'P8-D — after reset(), concurrent calls fire triggerSessionOpen exactly once more',
      (n) async {
        final (:session, :dashboard) = _buildService();

        // First concurrent session
        await Future.wait(
          List.generate(n, (_) => session.triggerIfNeeded()),
        );
        expect(dashboard.sessionOpenCallCount, equals(1),
            reason: 'First concurrent session should fire once (n=$n).');

        session.reset();

        // Second concurrent session
        await Future.wait(
          List.generate(n, (_) => session.triggerIfNeeded()),
        );
        expect(
          dashboard.sessionOpenCallCount,
          equals(2),
          reason:
              'After reset, concurrent calls should fire exactly once more '
              'for a total of 2 (n=$n).',
        );
      },
    );

    // -------------------------------------------------------------------------
    // Concrete spot-checks for clarity
    // -------------------------------------------------------------------------

    test('single call fires session-open once', () async {
      final (:session, :dashboard) = _buildService();
      await session.triggerIfNeeded();
      expect(dashboard.sessionOpenCallCount, equals(1));
    });

    test('second call within same session is a no-op', () async {
      final (:session, :dashboard) = _buildService();
      await session.triggerIfNeeded();
      await session.triggerIfNeeded();
      expect(dashboard.sessionOpenCallCount, equals(1));
    });

    test('reset allows one more trigger on next session', () async {
      final (:session, :dashboard) = _buildService();
      await session.triggerIfNeeded();
      session.reset();
      await session.triggerIfNeeded();
      expect(dashboard.sessionOpenCallCount, equals(2));
    });

    test('multiple resets each allow exactly one more trigger', () async {
      final (:session, :dashboard) = _buildService();

      for (var sessionNum = 1; sessionNum <= 5; sessionNum++) {
        if (sessionNum > 1) session.reset();
        // Multiple calls per session — only first should fire
        await session.triggerIfNeeded();
        await session.triggerIfNeeded();
        await session.triggerIfNeeded();
        expect(
          dashboard.sessionOpenCallCount,
          equals(sessionNum),
          reason: 'After $sessionNum sessions, count should be $sessionNum.',
        );
      }
    });

    test('3 concurrent calls fire exactly once', () async {
      final (:session, :dashboard) = _buildService();
      await Future.wait([
        session.triggerIfNeeded(),
        session.triggerIfNeeded(),
        session.triggerIfNeeded(),
      ]);
      expect(dashboard.sessionOpenCallCount, equals(1));
    });
  });
}
