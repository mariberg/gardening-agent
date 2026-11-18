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
      name: json['name'] as String,
      email: json['email'] as String,
      location: json['location'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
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
