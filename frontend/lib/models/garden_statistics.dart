class GardenStatistics {
  final int totalPlants;
  final int activeIssues;
  final int totalActions;

  const GardenStatistics({
    required this.totalPlants,
    required this.activeIssues,
    required this.totalActions,
  });

  factory GardenStatistics.fromJson(Map<String, dynamic> json) {
    return GardenStatistics(
      totalPlants: json['total_plants'] as int,
      activeIssues: json['active_issues'] as int,
      totalActions: json['total_actions'] as int,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'total_plants': totalPlants,
      'active_issues': activeIssues,
      'total_actions': totalActions,
    };
  }
}
