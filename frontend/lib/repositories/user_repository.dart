import '../models/user_profile.dart';
import '../models/garden_statistics.dart';

abstract class UserRepository {
  Future<UserProfile> getUserProfile();
  Future<GardenStatistics> getGardenStatistics();

  /// PATCH /api/v1/users/me
  Future<UserProfile> updateUserProfile(Map<String, String> fields);

  Future<void> signOut();
}
