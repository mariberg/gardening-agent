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
    this.summaryRefreshing = false,
  });

  final DashboardSummary summary;

  /// True while an older summary is shown and a newer one has been requested
  /// (after a plant was added, or when the app opened). The old text stays on
  /// screen until the new one arrives.
  final bool summaryRefreshing;

  /// True while the AI summary is null and polls are still scheduled.
  final bool summaryBeingPrepared;

  /// True after all retries are exhausted without receiving a summary.
  final bool summaryFallback;

  HomeLoaded copyWith({
    DashboardSummary? summary,
    bool? summaryBeingPrepared,
    bool? summaryFallback,
    bool? summaryRefreshing,
  }) =>
      HomeLoaded(
        summary: summary ?? this.summary,
        summaryBeingPrepared: summaryBeingPrepared ?? this.summaryBeingPrepared,
        summaryFallback: summaryFallback ?? this.summaryFallback,
        summaryRefreshing: summaryRefreshing ?? this.summaryRefreshing,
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
///
/// ### Waiting for a newer summary
/// The backend caches the summary, so a `GET` right after the garden changed
/// (or right after the app opened and asked for a refresh) returns the old one.
/// [refreshSummary] and `loadDashboard(expectUpdate: true)` therefore keep the
/// cached summary on screen (`summaryRefreshing: true`) and poll until one with
/// a later `generated_at` arrives, or the polls run out, in which case the old
/// summary simply stays.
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
  bool _disposed = false;

  // Waiting-for-a-newer-summary mode (see class docs).
  bool _awaitingUpdate = false;
  bool _baselineSet = false;
  DateTime? _baseline;

  /// The current state. Listeners are notified whenever it changes.
  HomeState get state => _state;

  // -------------------------------------------------------------------------
  // Public API
  // -------------------------------------------------------------------------

  /// Fetch the dashboard summary and start polling if the AI summary is not
  /// yet available.
  ///
  /// With [expectUpdate], a summary refresh is known to be under way, so the
  /// cached summary is shown straight away and polling continues until a newer
  /// one arrives.
  Future<void> loadDashboard({bool expectUpdate = false}) async {
    if (expectUpdate) {
      _awaitingUpdate = true;
      _baselineSet = false;
      _baseline = null;
      _pollCount = 0;
      _cancelPolling();
    }
    try {
      final summary = await _repo.getDashboardSummary();
      if (_disposed) return;

      if (_awaitingUpdate) {
        _onFetchWhileAwaitingUpdate(summary);
        return;
      }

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
      if (_disposed) return;
      // Network / server error during a poll attempt.
      _pollCount++;
      if (_pollCount < _maxPolls) {
        // Still have retries left — schedule next attempt silently.
        _scheduleNextPoll();
      } else if (_awaitingUpdate) {
        // Out of retries while waiting for a newer summary: keep what we have.
        _stopWaitingForUpdate();
      } else {
        // All retries exhausted via exceptions — emit fallback state.
        _cancelPolling();
        _emit(const HomeSummaryFallback());
      }
    }
  }

  /// Asks the backend to regenerate the summary (`POST /agent/session-open`),
  /// e.g. after a plant was added, then waits for the new one. The current
  /// summary stays visible, marked as refreshing, in the meantime.
  Future<void> refreshSummary(String userLocation) async {
    final current = _state;
    if (current is HomeLoaded) {
      _emit(current.copyWith(
        summaryRefreshing: current.summary.aiSummaryText != null,
        summaryFallback: false,
      ));
    }
    try {
      await _repo.triggerSessionOpen(userLocation);
    } catch (_) {
      // Fire-and-forget: if the trigger failed there is simply nothing newer to
      // wait for, and the polls below run out quietly.
    }
    if (_disposed) return;
    await loadDashboard(expectUpdate: true);
  }

  // -------------------------------------------------------------------------
  // Lifecycle
  // -------------------------------------------------------------------------

  /// Cancels any pending poll timer and disposes the notifier.
  @override
  void dispose() {
    _disposed = true;
    _cancelPolling();
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Private helpers
  // -------------------------------------------------------------------------

  void _emit(HomeState newState) {
    if (_disposed) return;
    _state = newState;
    notifyListeners();
  }

  /// True when [summary] is a real summary generated after the one that was on
  /// screen when the wait started.
  bool _isNewer(DashboardSummary summary) {
    if (summary.aiSummaryText == null) return false;
    final baseline = _baseline;
    if (baseline == null) return true;
    final generatedAt = summary.generatedAt;
    return generatedAt != null && generatedAt.isAfter(baseline);
  }

  void _onFetchWhileAwaitingUpdate(DashboardSummary summary) {
    if (!_baselineSet) {
      // First fetch: whatever is cached now is the one to replace.
      _baselineSet = true;
      _baseline = summary.generatedAt;
    } else if (_isNewer(summary)) {
      _awaitingUpdate = false;
      _cancelPolling();
      _emit(HomeLoaded(summary: summary));
      return;
    }

    if (_pollCount >= _maxPolls) {
      _stopWaitingForUpdate(latest: summary);
      return;
    }

    // Keep showing the best summary we have while waiting.
    final current = _state;
    final shown = current is HomeLoaded && current.summary.aiSummaryText != null
        ? current.summary
        : summary;
    final hasText = shown.aiSummaryText != null;
    _emit(HomeLoaded(
      summary: shown,
      summaryBeingPrepared: !hasText,
      summaryRefreshing: hasText,
    ));
    _scheduleNextPoll();
  }

  /// Gives up waiting for a newer summary and leaves the current one in place.
  void _stopWaitingForUpdate({DashboardSummary? latest}) {
    _awaitingUpdate = false;
    _cancelPolling();
    final current = _state;
    final shown = current is HomeLoaded ? current.summary : latest;
    if (shown == null) {
      _emit(const HomeSummaryFallback());
      return;
    }
    _emit(HomeLoaded(
      summary: shown,
      summaryFallback: shown.aiSummaryText == null,
    ));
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
