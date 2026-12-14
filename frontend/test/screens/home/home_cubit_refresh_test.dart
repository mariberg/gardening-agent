/// The backend caches the dashboard summary, so after the garden changes (or
/// the app opens and asks for a refresh) the first GET returns the old one.
/// These tests check that [HomeCubit] keeps the old summary visible and swaps
/// in the new one when it arrives.
library;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/models/dashboard_summary.dart';
import 'package:garden_app/repositories/dashboard_repository.dart';
import 'package:garden_app/screens/home/home_cubit.dart';

DashboardSummary _summary(String text, DateTime at) => DashboardSummary(
  aiSummaryText: text,
  weatherChips: const [],
  generatedAt: at,
);

final _old = _summary('One plant.', DateTime.utc(2026, 12, 14, 8));
final _new = _summary('Two plants.', DateTime.utc(2026, 12, 14, 9));

/// Serves [_old] until [flipAfterCalls] summary fetches have happened, then
/// [_new]. Counts trigger calls.
class _Repo implements DashboardRepository {
  _Repo({this.flipAfterCalls = 3});

  final int flipAfterCalls;
  int fetches = 0;
  final triggered = <String>[];
  bool failTrigger = false;

  @override
  Future<DashboardSummary> getDashboardSummary() async {
    fetches++;
    return fetches > flipAfterCalls ? _new : _old;
  }

  @override
  Future<void> triggerSessionOpen(String userLocation) async {
    if (failTrigger) throw Exception('offline');
    triggered.add(userLocation);
  }
}

void main() {
  test('refreshSummary keeps the old summary, then shows the new one', () {
    fakeAsync((async) {
      final repo = _Repo();
      final cubit = HomeCubit(repo, maxPolls: 10);

      cubit.loadDashboard();
      async.flushMicrotasks();
      expect((cubit.state as HomeLoaded).summary.aiSummaryText, 'One plant.');
      expect((cubit.state as HomeLoaded).summaryRefreshing, isFalse);

      cubit.refreshSummary('London');
      async.flushMicrotasks();
      expect(repo.triggered, ['London']);
      var state = cubit.state as HomeLoaded;
      // Still the old text, marked as refreshing.
      expect(state.summary.aiSummaryText, 'One plant.');
      expect(state.summaryRefreshing, isTrue);

      // Still old after the first polls...
      async.elapse(const Duration(seconds: 5));
      state = cubit.state as HomeLoaded;
      expect(state.summary.aiSummaryText, 'One plant.');
      expect(state.summaryRefreshing, isTrue);

      // ...then the new one lands and the indicator goes away.
      async.elapse(const Duration(seconds: 15));
      state = cubit.state as HomeLoaded;
      expect(state.summary.aiSummaryText, 'Two plants.');
      expect(state.summaryRefreshing, isFalse);

      // And polling stopped.
      final fetches = repo.fetches;
      async.elapse(const Duration(minutes: 1));
      expect(repo.fetches, fetches);
      cubit.dispose();
    });
  });

  test('gives up quietly and keeps the old summary if none ever arrives', () {
    fakeAsync((async) {
      final repo = _Repo(flipAfterCalls: 1 << 30);
      final cubit = HomeCubit(repo, maxPolls: 3);

      cubit.loadDashboard();
      async.flushMicrotasks();
      cubit.refreshSummary('London');
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 2));

      final state = cubit.state as HomeLoaded;
      expect(state.summary.aiSummaryText, 'One plant.');
      expect(state.summaryRefreshing, isFalse);
      expect(state.summaryFallback, isFalse);
      cubit.dispose();
    });
  });

  test('a failed trigger does not break the cubit', () {
    fakeAsync((async) {
      final repo = _Repo()..failTrigger = true;
      final cubit = HomeCubit(repo, maxPolls: 2);

      cubit.loadDashboard();
      async.flushMicrotasks();
      cubit.refreshSummary('London');
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 1));

      final state = cubit.state as HomeLoaded;
      expect(state.summary.aiSummaryText, isNotNull);
      expect(state.summaryRefreshing, isFalse);
      cubit.dispose();
    });
  });

  test('loadDashboard(expectUpdate) shows the cached summary at once and '
      'swaps in the fresh one', () {
    fakeAsync((async) {
      final repo = _Repo(flipAfterCalls: 2);
      final cubit = HomeCubit(repo, maxPolls: 10);

      cubit.loadDashboard(expectUpdate: true);
      async.flushMicrotasks();
      var state = cubit.state as HomeLoaded;
      expect(state.summary.aiSummaryText, 'One plant.');
      expect(state.summaryRefreshing, isTrue);

      async.elapse(const Duration(seconds: 15));
      state = cubit.state as HomeLoaded;
      expect(state.summary.aiSummaryText, 'Two plants.');
      expect(state.summaryRefreshing, isFalse);
      cubit.dispose();
    });
  });

  test('with nothing cached yet it waits for the first summary', () {
    fakeAsync((async) {
      final repo = _EmptyThenReady();
      final cubit = HomeCubit(repo, maxPolls: 10);

      cubit.loadDashboard(expectUpdate: true);
      async.flushMicrotasks();
      var state = cubit.state as HomeLoaded;
      expect(state.summaryBeingPrepared, isTrue);
      expect(state.summaryRefreshing, isFalse);

      async.elapse(const Duration(seconds: 10));
      state = cubit.state as HomeLoaded;
      expect(state.summary.aiSummaryText, 'Two plants.');
      expect(state.summaryBeingPrepared, isFalse);
      cubit.dispose();
    });
  });
}

class _EmptyThenReady implements DashboardRepository {
  int fetches = 0;

  @override
  Future<DashboardSummary> getDashboardSummary() async {
    fetches++;
    return fetches < 3 ? const DashboardSummary.empty() : _new;
  }

  @override
  Future<void> triggerSessionOpen(String userLocation) async {}
}
