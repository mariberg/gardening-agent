import '../../models/dashboard_summary.dart';
import '../../repositories/dashboard_repository.dart';

class MockDashboardRepository implements DashboardRepository {
  @override
  Future<DashboardSummary> getDashboardSummary() async {
    return DashboardSummary(
      aiSummaryText:
          'Rain expected tomorrow — hold off watering your tomatoes. '
          'Your basil is due for pruning; pinching the flower buds now will '
          'extend the harvest by weeks.',
      weatherChips: const [
        WeatherChip(label: '18°C today'),
        WeatherChip(label: 'Rain tomorrow'),
      ],
      generatedAt: DateTime.utc(2024, 6, 1, 8, 0, 0),
    );
  }

  @override
  Future<void> triggerSessionOpen(String userLocation) async {
    // No-op stub — fire-and-forget in mock
  }
}
