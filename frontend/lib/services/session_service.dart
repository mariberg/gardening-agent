import 'dart:async';
import 'package:flutter/foundation.dart';
import '../repositories/dashboard_repository.dart';
import '../repositories/user_repository.dart';

class SessionService {
  bool _triggered = false;
  final DashboardRepository _dashboardRepo;
  final UserRepository _userRepo;

  SessionService({
    required DashboardRepository dashboardRepo,
    required UserRepository userRepo,
  })  : _dashboardRepo = dashboardRepo,
        _userRepo = userRepo;

  /// Call from the first authenticated screen's initState / didChangeDependencies.
  /// Sets _triggered immediately so concurrent calls are no-ops.
  ///
  /// Returns true when this call asked the backend to refresh the dashboard
  /// summary, so the caller knows a newer summary is on its way.
  Future<bool> triggerIfNeeded() async {
    if (_triggered) return false;
    _triggered = true;
    try {
      final profile = await _userRepo.getUserProfile();
      unawaited(
        _dashboardRepo.triggerSessionOpen(profile.location),
      );
      return true;
    } catch (e) {
      // Fire-and-forget: log but don't propagate
      debugPrint('[session-open] profile fetch failed: $e');
      return false;
    }
  }

  /// Call on signOut or app background to reset for the next session.
  void reset() => _triggered = false;
}
