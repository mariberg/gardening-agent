import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/dashboard_summary.dart';
import '../../repositories/dashboard_repository.dart';

// ---------------------------------------------------------------------------
// State classes
// ---------------------------------------------------------------------------

/// Base class for all [HomeCubit] states.
sealed class HomeState {
  const HomeState();
}

/// Initial state before any load has been requested.
class HomeInitial extends HomeState {
  const HomeInitial();
}

/// Data has been fetched. [summaryBeingPrepared] is true when
/// [summary.aiSummaryText] is null and polling is in progress.
/// [summaryFallback] is true when all retries have been exhausted and
/// the AI summary is still unavailable.
class HomeLoaded extends HomeState {
  const HomeLoaded({
    required this.summary,
    this.summaryBeingPrepared = false,
    this.summaryFallback = false,
  });

  final DashboardSummary summary;

  /// True while the AI summary is null and polls are still scheduled.
  final bool summaryBeingPrepared;

  /// True after all retries are exhausted without receiving a summary.
  final bool summaryFallback;

  HomeLoaded copyWith({
    DashboardSummary? summary,
    bool? summaryBeingPrepared,
    bool? summaryFallback,
  }) =>
      HomeLoaded(
        summary: summary ?? this.summary,
        summaryBeingPrepared: summaryBeingPrepared ?? this.summaryBeingPrepared,
        summaryFallback: summaryFallback ?? this.summaryFallback,
      );
}

/// Emitted when every poll attempt has thrown an exception and no
/// [DashboardSummary] object was ever successfully returned.
class HomeSummaryFallback extends HomeState {
  const HomeSummaryFallback();
}

// ---------------------------------------------------------------------------
// HomeCubit
// ---------------------------------------------------------------------------

/// Manages the dashboard-summary fetch and automatic retry/polling cycle.
///
/// Uses [ChangeNotifier] so the existing [StatefulWidget]-based screens can
/// listen without requiring a separate state-management library.
///
/// ### Polling behaviour (Requirements 6.3–6.6, 19.3)
/// 1. On [loadDashboard], call [DashboardRepository.getDashboardSummary].
/// 2. If [DashboardSummary.aiSummaryText] is non-null → emit [HomeLoaded] and
///    cancel any pending timer.
/// 3. If null and `_pollCount < _maxPolls` → emit [HomeLoaded] with
///    `summaryBeingPrepared: true` and schedule a 5-second retry.
/// 4. If null and polls exhausted → emit [HomeLoaded] with
///    `summaryFallback: true` and cancel the timer.
/// 5. On exception during a poll: increment counter and schedule the next
///    retry. On the final failure: emit [HomeSummaryFallback] and cancel the
///    timer.
class HomeCubit extends ChangeNotifier {
  HomeCubit(this._repo, {int maxPolls = defaultMaxPolls}) : _maxPolls = maxPolls;

  final DashboardRepository _repo;

  /// Default number of 5-second retries (~100 s). The backend generates the
  /// summary asynchronously with a Bedrock agent, which can take over a minute.
  static const int defaultMaxPolls = 20;

  final int _maxPolls;

  HomeState _state = const HomeInitial();
  Timer? _pollTimer;
  int _pollCount = 0;

  /// The current state. Listeners are notified whenever it changes.
  HomeState get state => _state;

  // -------------------------------------------------------------------------
  // Public API
  // -------------------------------------------------------------------------

  /// Fetch the dashboard summary and start polling if the AI summary is not
  /// yet available.
  Future<void> loadDashboard() async {
    try {
      final summary = await _repo.getDashboardSummary();

      if (summary.aiSummaryText != null) {
        // AI summary is ready — display it and stop polling.
        _emit(HomeLoaded(summary: summary));
        _cancelPolling();
      } else if (_pollCount < _maxPolls) {
        // AI summary not ready yet — show "being prepared" and schedule retry.
        _emit(HomeLoaded(summary: summary, summaryBeingPrepared: true));
        _scheduleNextPoll();
      } else {
        // Retries exhausted without receiving a summary.
        _cancelPolling();
        _emit(HomeLoaded(summary: summary, summaryFallback: true));
      }
    } catch (e) {
      // Network / server error during a poll attempt.
      _pollCount++;
      if (_pollCount < _maxPolls) {
        // Still have retries left — schedule next attempt silently.
        _scheduleNextPoll();
      } else {
        // All retries exhausted via exceptions — emit fallback state.
        _cancelPolling();
        _emit(const HomeSummaryFallback());
      }
    }
  }

  // -------------------------------------------------------------------------
  // Lifecycle
  // -------------------------------------------------------------------------

  /// Cancels any pending poll timer and disposes the notifier.
  @override
  void dispose() {
    _cancelPolling();
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Private helpers
  // -------------------------------------------------------------------------

  void _emit(HomeState newState) {
    _state = newState;
    notifyListeners();
  }

  void _scheduleNextPoll() {
    _pollTimer?.cancel();
    _pollTimer = Timer(const Duration(seconds: 5), () {
      _pollCount++;
      loadDashboard();
    });
  }

  void _cancelPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }
}
