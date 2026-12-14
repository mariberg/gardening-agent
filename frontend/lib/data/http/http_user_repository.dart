import 'dart:convert';

import '../../auth/auth_service.dart';
import '../../models/garden_location.dart';
import '../../models/garden_statistics.dart';
import '../../models/user_profile.dart';
import '../../network/api_client.dart';
import '../../repositories/user_repository.dart';

class HttpUserRepository implements UserRepository {
  final ApiClient _client;
  final AuthService _authService;

  HttpUserRepository(this._client, this._authService);

  @override
  Future<UserProfile> getUserProfile() async {
    final resp = await _client.get('/api/v1/users/me');
    return UserProfile.fromJson(jsonDecode(resp.body) as Map<String, dynamic>);
  }

  /// POST /api/v1/users/me — idempotent: creates the profile and garden for a
  /// brand-new user, or returns the existing profile.
  @override
  Future<UserProfile> ensureProfile() async {
    final resp = await _client.post('/api/v1/users/me');
    return UserProfile.fromJson(jsonDecode(resp.body) as Map<String, dynamic>);
  }

  @override
  Future<GardenStatistics> getGardenStatistics() async {
    final resp = await _client.get('/api/v1/users/me/stats');
    return GardenStatistics.fromJson(
      jsonDecode(resp.body) as Map<String, dynamic>,
    );
  }

  @override
  Future<UserProfile> updateUserProfile(Map<String, String> fields) async {
    final resp = await _client.patch('/api/v1/users/me', body: fields);
    return UserProfile.fromJson(jsonDecode(resp.body) as Map<String, dynamic>);
  }

  @override
  Future<UserProfile> updateLocation(GardenLocation location) async {
    final resp = await _client.patch(
      '/api/v1/users/me',
      body: {'location': location.toApiJson()},
    );
    return UserProfile.fromJson(jsonDecode(resp.body) as Map<String, dynamic>);
  }

  @override
  Future<void> signOut() async {
    await _authService.signOut();
  }
}
