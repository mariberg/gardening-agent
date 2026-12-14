import '../models/garden_location.dart';
import '../models/user_profile.dart';
import '../models/garden_statistics.dart';

abstract class UserRepository {
  Future<UserProfile> getUserProfile();

  /// POST /api/v1/users/me — makes sure the signed-in user has a profile and
  /// garden (created on first sign-in after sign-up). Safe to call every time.
  Future<UserProfile> ensureProfile();
  Future<GardenStatistics> getGardenStatistics();

  /// PATCH /api/v1/users/me
  Future<UserProfile> updateUserProfile(Map<String, String> fields);

  /// PATCH /api/v1/users/me with the garden's `location`. The backend uses the
  /// coordinates to fetch weather.
  Future<UserProfile> updateLocation(GardenLocation location);

  Future<void> signOut();
}
