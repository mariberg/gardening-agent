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
  Future<void> triggerIfNeeded() async {
    if (_triggered) return;
    _triggered = true;
    try {
      final profile = await _userRepo.getUserProfile();
      unawaited(
        _dashboardRepo.triggerSessionOpen(profile.location),
      );
    } catch (e) {
      // Fire-and-forget: log but don't propagate
      debugPrint('[session-open] profile fetch failed: $e');
    }
  }

  /// Call on signOut or app background to reset for the next session.
  void reset() => _triggered = false;
}
