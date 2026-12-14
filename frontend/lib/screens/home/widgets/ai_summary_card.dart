import 'package:flutter/material.dart';

import '../../../models/dashboard_summary.dart';
import '../../../theme/app_colors.dart';
import 'weather_chip.dart';

/// A semi-transparent card displaying an AI-generated garden summary with
/// weather chips. Sits inside the dark-green [DashboardHeader].
class AiSummaryCard extends StatelessWidget {
  const AiSummaryCard({
    super.key,
    required this.summaryText,
    required this.weatherChips,
    this.refreshing = false,
  });

  /// True while a newer summary is being generated. The current text stays
  /// visible and a small "Updating" note shows next to the badge.
  final bool refreshing;

  /// The AI-generated summary text to display.
  /// When null the card shows a "being prepared" placeholder (Requirement 6.3).
  final String? summaryText;

  /// Weather data chips shown below the summary text.
  final List<WeatherChip> weatherChips;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.heroCardOverlay,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // AI summary badge row
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: AppColors.heroSubtitle,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              const Text(
                'AI summary',
                style: TextStyle(
                  color: AppColors.heroSubtitle,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (refreshing) ...[
                const Spacer(),
                const SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(
                    key: Key('ai_summary_refreshing'),
                    strokeWidth: 1.5,
                    color: AppColors.heroSubtitle,
                  ),
                ),
                const SizedBox(width: 6),
                const Text(
                  'Updating',
                  style: TextStyle(
                    color: AppColors.heroSubtitle,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          // Summary text
          Text(
            summaryText ?? 'Your garden summary is being prepared',
            style: TextStyle(
              color: summaryText != null
                  ? AppColors.heroMuted
                  : AppColors.heroSubtitle,
              fontSize: 14,
              height: 1.5,
              fontStyle: summaryText == null ? FontStyle.italic : FontStyle.normal,
            ),
          ),
          const SizedBox(height: 12),
          // Weather chips row
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: weatherChips
                .map((chip) => WeatherChipWidget(chip: chip))
                .toList(),
          ),
        ],
      ),
    );
  }
}
