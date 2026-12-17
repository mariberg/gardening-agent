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

  /// Null when the backend has no cached summary yet (e.g. a `session_open`
  /// task was just triggered and has not finished).
  final DateTime? generatedAt;

  /// True while the garden has changed since this summary was generated and a
  /// newer one is on its way (a plant was added, an action was logged). The old
  /// summary is still returned meanwhile.
  final bool refreshing;

  const DashboardSummary({
    required this.aiSummaryText,
    required this.weatherChips,
    this.generatedAt,
    this.refreshing = false,
  });

  /// An empty summary with no text, chips or timestamp. Used while the
  /// dashboard summary is still being prepared.
  const DashboardSummary.empty()
    : aiSummaryText = null,
      weatherChips = const [],
      generatedAt = null,
      refreshing = false;

  factory DashboardSummary.fromJson(Map<String, dynamic> json) {
    final generatedAtRaw = json['generated_at'];
    return DashboardSummary(
      aiSummaryText: json['ai_summary_text'] as String?,
      weatherChips: (json['weather_chips'] as List<dynamic>? ?? [])
          .map((e) => WeatherChip.fromJson(e as Map<String, dynamic>))
          .toList(),
      generatedAt: generatedAtRaw is String
          ? DateTime.tryParse(generatedAtRaw)
          : null,
      refreshing: json['refreshing'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'ai_summary_text': aiSummaryText,
    'weather_chips': weatherChips.map((c) => c.toJson()).toList(),
    'generated_at': generatedAt?.toIso8601String(),
  };
}
