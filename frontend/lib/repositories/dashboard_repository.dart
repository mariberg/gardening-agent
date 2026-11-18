import '../models/dashboard_summary.dart';

abstract class DashboardRepository {
  Future<DashboardSummary> getDashboardSummary();

  /// POST /api/v1/agent/session-open (fire-and-forget)
  Future<void> triggerSessionOpen(String userLocation);
}
