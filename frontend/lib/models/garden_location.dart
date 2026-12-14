/// A place the user picked for their garden, with the coordinates the backend
/// needs to fetch weather. [label] is the human-readable name, e.g.
/// "London, England, United Kingdom".
class GardenLocation {
  final double latitude;
  final double longitude;
  final String label;

  const GardenLocation({
    required this.latitude,
    required this.longitude,
    required this.label,
  });

  factory GardenLocation.fromJson(Map<String, dynamic> json) => GardenLocation(
    latitude: (json['latitude'] as num).toDouble(),
    longitude: (json['longitude'] as num).toDouble(),
    label: json['label'] as String,
  );

  Map<String, dynamic> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    'label': label,
  };

  /// The `location` object `PATCH /api/v1/users/me` expects.
  Map<String, dynamic> toApiJson() => {
    'latitude': latitude,
    'longitude': longitude,
    'city': label,
  };

  @override
  bool operator ==(Object other) =>
      other is GardenLocation &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.label == label;

  @override
  int get hashCode => Object.hash(latitude, longitude, label);
}
