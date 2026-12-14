class UserProfile {
  final String userId;
  final String name;
  final String email;
  final String location;
  final DateTime createdAt;

  const UserProfile({
    required this.userId,
    required this.name,
    required this.email,
    required this.location,
    required this.createdAt,
  });

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      userId: json['user_id'] as String,
      // A newly provisioned profile can lack a name or email.
      name: json['name'] as String? ?? '',
      email: json['email'] as String? ?? '',
      location: _locationLabel(json['location']),
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  /// Turns the API's `location` into the label the UI shows.
  ///
  /// The backend returns an object (`{latitude, longitude, city?}`); older
  /// mocks and docs use a plain string. Both are accepted. For an object, the
  /// city is preferred, then "lat, lon" rounded to 2 decimals, then ''.
  static String _locationLabel(Object? raw) {
    if (raw is String) return raw;
    if (raw is Map) {
      final city = raw['city'];
      if (city is String && city.trim().isNotEmpty) return city.trim();
      final lat = raw['latitude'];
      final lon = raw['longitude'];
      if (lat is num && lon is num) {
        return '${lat.toStringAsFixed(2)}, ${lon.toStringAsFixed(2)}';
      }
    }
    return '';
  }

  Map<String, dynamic> toJson() {
    return {
      'user_id': userId,
      'name': name,
      'email': email,
      'location': location,
      'created_at': createdAt.toIso8601String(),
    };
  }
}
