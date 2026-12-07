/// Property-Based Test — Dashboard polling stops at most after 3 retries
///
/// **Property 7: Dashboard polling stops at most after 3 retries**
/// **Validates: Requirements 6.5, 19.3**
///
/// For ANY sequence of getDashboardSummary() responses where aiSummaryText is
/// always null, HomeCubit must call getDashboardSummary() at most 4 times total
/// (1 initial + 3 retries) and must not schedule further polls after that,
/// regardless of how many would otherwise be attempted.
library;

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:glados/glados.dart';

import 'package:garden_app/models/dashboard_summary.dart';
import 'package:garden_app/repositories/dashboard_repository.dart';
import 'package:garden_app/screens/home/home_cubit.dart';

// ---------------------------------------------------------------------------
// Fake DashboardRepository
// ---------------------------------------------------------------------------

/// A [DashboardRepository] that always returns a [DashboardSummary] with
/// [aiSummaryText] == null (simulating an AI summary still being prepared).
///
/// Tracks the number of times [getDashboardSummary] has been called.
class _NullSummaryRepository implements DashboardRepository {
  int callCount = 0;

  static final DashboardSummary _nullSummary = DashboardSummary(
    aiSummaryText: null,
    weatherChips: const [],
    generatedAt: DateTime(2024, 1, 1),
  );

  @override
  Future<DashboardSummary> getDashboardSummary() async {
    callCount++;
    return _nullSummary;
  }

  @override
  Future<void> triggerSessionOpen(String userLocation) async {}
}

// ---------------------------------------------------------------------------
// Helper — run N poll cycles under fake_async
// ---------------------------------------------------------------------------

/// Drives [HomeCubit.loadDashboard] through [attempts] timer ticks using
/// [FakeAsync] to control time without real waiting.
///
/// Returns the final [callCount] on the repository after all ticks.
int _runPollingCycles(int attempts) {
  final repo = _NullSummaryRepository();
  final cubit = HomeCubit(repo, maxPolls: 3);

  late int finalCallCount;

  fakeAsync((fake) {
    // Initial load.
    cubit.loadDashboard();
    fake.flushMicrotasks();

    // Advance through up to [attempts] additional 5-second intervals.
    // Each tick fires the scheduled timer (if any) which triggers the next
    // loadDashboard() call.
    for (var i = 0; i < attempts; i++) {
      fake.elapse(const Duration(seconds: 5));
      fake.flushMicrotasks();
    }

    finalCallCount = repo.callCount;
  });

  cubit.dispose();
  return finalCallCount;
}

// ---------------------------------------------------------------------------
// Generator: large N values (≥ 4) representing "many polling attempts"
// ---------------------------------------------------------------------------

/// Generates integers in the range [4, 20] — values well beyond the 3-retry
/// cap, so the property would fail if the cubit did not stop scheduling polls.
final _largeAttemptCount = any.intInRange(4, 21);

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  group('Property 7: Dashboard polling stops at most after 3 retries', () {
    // -------------------------------------------------------------------------
    // PBT core: for any N ≥ 4 poll cycles, getDashboardSummary is called ≤ 4x
    // -------------------------------------------------------------------------

    Glados<int>(_largeAttemptCount).test(
      'getDashboardSummary() is called at most 4 times total '
      '(1 initial + 3 retries) for any N ≥ 4 attempted cycles',
      (attempts) {
        final callCount = _runPollingCycles(attempts);

        expect(
          callCount,
          lessThanOrEqualTo(4),
          reason:
              'With N=$attempts attempted 5-second ticks, '
              'getDashboardSummary was called $callCount times — '
              'expected at most 4 (Requirements 6.5, 19.3).',
        );
      },
    );

    // -------------------------------------------------------------------------
    // Concrete spot-checks
    // -------------------------------------------------------------------------

    test(
      'initial load only (0 extra ticks) → called exactly 1 time',
      () {
        final repo = _NullSummaryRepository();
        final cubit = HomeCubit(repo, maxPolls: 3);

        fakeAsync((fake) {
          cubit.loadDashboard();
          fake.flushMicrotasks();
          expect(repo.callCount, equals(1));
        });

        cubit.dispose();
      },
    );

    test(
      '1 extra tick (first retry) → called exactly 2 times',
      () {
        final repo = _NullSummaryRepository();
        final cubit = HomeCubit(repo, maxPolls: 3);

        fakeAsync((fake) {
          cubit.loadDashboard();
          fake.flushMicrotasks();
          fake.elapse(const Duration(seconds: 5));
          fake.flushMicrotasks();
          expect(repo.callCount, equals(2));
        });

        cubit.dispose();
      },
    );

    test(
      '3 extra ticks (all retries) → called exactly 4 times',
      () {
        final repo = _NullSummaryRepository();
        final cubit = HomeCubit(repo, maxPolls: 3);

        fakeAsync((fake) {
          cubit.loadDashboard();
          fake.flushMicrotasks();

          for (var i = 0; i < 3; i++) {
            fake.elapse(const Duration(seconds: 5));
            fake.flushMicrotasks();
          }

          expect(repo.callCount, equals(4));
        });

        cubit.dispose();
      },
    );

    test(
      'no further timer fires after the 4th call (retries exhausted)',
      () {
        final repo = _NullSummaryRepository();
        final cubit = HomeCubit(repo, maxPolls: 3);

        fakeAsync((fake) {
          cubit.loadDashboard();
          fake.flushMicrotasks();

          // Exhaust all 3 retries.
          for (var i = 0; i < 3; i++) {
            fake.elapse(const Duration(seconds: 5));
            fake.flushMicrotasks();
          }

          final countAfterExhaustion = repo.callCount;
          expect(countAfterExhaustion, equals(4));

          // Advance far into the future — no new calls should be scheduled.
          fake.elapse(const Duration(minutes: 5));
          fake.flushMicrotasks();

          expect(
            repo.callCount,
            equals(countAfterExhaustion),
            reason:
                'No additional getDashboardSummary() calls should occur '
                'after all 3 retries are exhausted.',
          );
        });

        cubit.dispose();
      },
    );

    test(
      'final state is HomeLoaded with summaryFallback: true after retries exhausted',
      () {
        final repo = _NullSummaryRepository();
        final cubit = HomeCubit(repo, maxPolls: 3);

        fakeAsync((fake) {
          cubit.loadDashboard();
          fake.flushMicrotasks();

          for (var i = 0; i < 3; i++) {
            fake.elapse(const Duration(seconds: 5));
            fake.flushMicrotasks();
          }

          final state = cubit.state;
          expect(state, isA<HomeLoaded>());
          expect(
            (state as HomeLoaded).summaryFallback,
            isTrue,
            reason:
                'State should be HomeLoaded with summaryFallback=true after '
                'exhausting all 3 retries with null aiSummaryText.',
          );
        });

        cubit.dispose();
      },
    );

    test(
      'polling stops immediately when aiSummaryText becomes non-null',
      () {
        int callCount = 0;
        final repo = _NullSummaryRepository();
        final cubit = HomeCubit(repo, maxPolls: 3);

        // Replace the standard stub with one that returns non-null on 2nd call.
        final switchRepo = _SwitchingRepository(switchOnCall: 2);
        final switchCubit = HomeCubit(switchRepo, maxPolls: 3);

        fakeAsync((fake) {
          switchCubit.loadDashboard();
          fake.flushMicrotasks();

          // First retry fires — will return non-null summary.
          fake.elapse(const Duration(seconds: 5));
          fake.flushMicrotasks();

          callCount = switchRepo.callCount;

          // Advance far — no more polls expected.
          fake.elapse(const Duration(minutes: 5));
          fake.flushMicrotasks();

          expect(switchRepo.callCount, equals(callCount),
              reason: 'No additional polls expected once summary is ready.');

          final state = switchCubit.state;
          expect(state, isA<HomeLoaded>());
          expect((state as HomeLoaded).summaryBeingPrepared, isFalse);
          expect(state.summaryFallback, isFalse);
        });

        switchCubit.dispose();
        cubit.dispose();
      },
    );
  });
}

// ---------------------------------------------------------------------------
// Helper repository: returns null until [switchOnCall], then non-null
// ---------------------------------------------------------------------------

class _SwitchingRepository implements DashboardRepository {
  final int switchOnCall;
  int callCount = 0;

  _SwitchingRepository({required this.switchOnCall});

  @override
  Future<DashboardSummary> getDashboardSummary() async {
    callCount++;
    final text = callCount >= switchOnCall ? 'AI summary ready!' : null;
    return DashboardSummary(
      aiSummaryText: text,
      weatherChips: const [],
      generatedAt: DateTime(2024, 1, 1),
    );
  }

  @override
  Future<void> triggerSessionOpen(String userLocation) async {}
}
