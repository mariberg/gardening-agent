import '../../models/garden_location.dart';
import '../../models/garden_statistics.dart';
import '../../models/user_profile.dart';
import '../../repositories/user_repository.dart';

class MockUserRepository implements UserRepository {
  UserProfile _profile = UserProfile(
    userId: 'user-001',
    name: 'Sarah Green',
    email: 'sarah@garden.app',
    location: 'London, UK',
    createdAt: DateTime(2024, 11, 1),
  );

  @override
  Future<UserProfile> getUserProfile() async {
    return _profile;
  }

  @override
  Future<UserProfile> ensureProfile() async => _profile;

  @override
  Future<GardenStatistics> getGardenStatistics() async {
    return const GardenStatistics(
      totalPlants: 3,
      activeIssues: 1,
      totalActions: 12,
    );
  }

  @override
  Future<void> signOut() async {
    // No-op for mock implementation
  }

  @override
  Future<UserProfile> updateLocation(GardenLocation location) async {
    _profile = UserProfile(
      userId: _profile.userId,
      name: _profile.name,
      email: _profile.email,
      location: location.label,
      createdAt: _profile.createdAt,
    );
    return _profile;
  }

  @override
  Future<UserProfile> updateUserProfile(Map<String, String> fields) async {
    _profile = UserProfile(
      userId: _profile.userId,
      name: fields['name'] ?? _profile.name,
      email: fields['email'] ?? _profile.email,
      location: fields['location'] ?? _profile.location,
      createdAt: _profile.createdAt,
    );
    return _profile;
  }
}
