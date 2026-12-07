/// Tests for the nullable [DashboardSummary.generatedAt] handling.
///
/// **Validates: Requirements 13.4**
library;

import 'package:glados/glados.dart';

import 'package:garden_app/models/dashboard_summary.dart';

void main() {
  group('DashboardSummary.fromJson', () {
    test('parses a valid generated_at', () {
      final s = DashboardSummary.fromJson({
        'ai_summary_text': 'Hello',
        'weather_chips': [
          {'label': '18°C', 'icon': 'sun'}
        ],
        'generated_at': '2024-06-01T08:00:00.000Z',
      });
      expect(s.generatedAt, DateTime.utc(2024, 6, 1, 8));
      expect(s.aiSummaryText, 'Hello');
      expect(s.weatherChips.single.label, '18°C');
    });

    test('null generated_at parses to null', () {
      final s = DashboardSummary.fromJson({
        'ai_summary_text': null,
        'weather_chips': <dynamic>[],
        'generated_at': null,
      });
      expect(s.generatedAt, isNull);
      expect(s.aiSummaryText, isNull);
    });

    test('missing keys parse without throwing', () {
      final s = DashboardSummary.fromJson(<String, dynamic>{});
      expect(s.generatedAt, isNull);
      expect(s.aiSummaryText, isNull);
      expect(s.weatherChips, isEmpty);
    });

    test('malformed generated_at (bad string or wrong type) parses to null',
        () {
      expect(
          DashboardSummary.fromJson({'generated_at': 'not-a-date'})
              .generatedAt,
          isNull);
      expect(DashboardSummary.fromJson({'generated_at': 12345}).generatedAt,
          isNull);
      expect(DashboardSummary.fromJson({'generated_at': ''}).generatedAt,
          isNull);
    });

    Glados(any.letterOrDigits).test('any string generated_at never throws', (raw) {
      final s = DashboardSummary.fromJson({'generated_at': raw});
      expect(s.generatedAt, equals(DateTime.tryParse(raw)));
    });
  });

  group('DashboardSummary.empty / toJson', () {
    test('empty has no text, chips or timestamp', () {
      const s = DashboardSummary.empty();
      expect(s.aiSummaryText, isNull);
      expect(s.weatherChips, isEmpty);
      expect(s.generatedAt, isNull);
    });

    test('empty round-trips through toJson/fromJson', () {
      final json = const DashboardSummary.empty().toJson();
      expect(json['generated_at'], isNull);

      final back = DashboardSummary.fromJson(json);
      expect(back.aiSummaryText, isNull);
      expect(back.weatherChips, isEmpty);
      expect(back.generatedAt, isNull);
    });

    test('populated summary round-trips through toJson/fromJson', () {
      final original = DashboardSummary(
        aiSummaryText: 'Water the basil',
        weatherChips: const [
          WeatherChip(label: 'Rain tomorrow', icon: 'rain'),
          WeatherChip(label: '18°C'),
        ],
        generatedAt: DateTime.utc(2024, 6, 1, 8),
      );

      final back = DashboardSummary.fromJson(original.toJson());

      expect(back.aiSummaryText, original.aiSummaryText);
      expect(back.generatedAt, original.generatedAt);
      expect(back.weatherChips.map((c) => c.label),
          original.weatherChips.map((c) => c.label));
      expect(back.weatherChips.map((c) => c.icon),
          original.weatherChips.map((c) => c.icon));
    });
  });
}
