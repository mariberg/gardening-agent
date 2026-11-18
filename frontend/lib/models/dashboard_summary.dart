class WeatherChip {
  final String label;
  final String? icon;

  const WeatherChip({required this.label, this.icon});

  factory WeatherChip.fromJson(Map<String, dynamic> json) => WeatherChip(
        label: json['label'] as String,
        icon: json['icon'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'label': label,
        if (icon != null) 'icon': icon,
      };
}

class DashboardSummary {
  final String? aiSummaryText;
  final List<WeatherChip> weatherChips;
  final DateTime generatedAt;

  const DashboardSummary({
    required this.aiSummaryText,
    required this.weatherChips,
    required this.generatedAt,
  });

  factory DashboardSummary.fromJson(Map<String, dynamic> json) =>
      DashboardSummary(
        aiSummaryText: json['ai_summary_text'] as String?,
        weatherChips: (json['weather_chips'] as List<dynamic>? ?? [])
            .map((e) => WeatherChip.fromJson(e as Map<String, dynamic>))
            .toList(),
        generatedAt: DateTime.parse(json['generated_at'] as String),
      );

  Map<String, dynamic> toJson() => {
        'ai_summary_text': aiSummaryText,
        'weather_chips': weatherChips.map((c) => c.toJson()).toList(),
        'generated_at': generatedAt.toIso8601String(),
      };
}
