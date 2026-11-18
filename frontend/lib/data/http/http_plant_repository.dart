import 'dart:convert';

import '../../models/plant_instance.dart';
import '../../network/api_client.dart';
import '../../repositories/plant_repository.dart';

/// HTTP implementation of [PlantRepository] that calls the live REST API.
///
/// Requirements 4.1, 4.4, 4.5, 4.6, 4.7, 5.1, 8.1, 18.1.
class HttpPlantRepository implements PlantRepository {
  final ApiClient _client;

  HttpPlantRepository(this._client);

  /// GET /api/v1/plants — returns all plant instances for the current user.
  ///
  /// Returns an empty list when the endpoint responds with 404 (no plants yet).
  /// Rethrows all other [ApiException]s. Wraps non-[ApiException] OS-level
  /// errors as [ApiException] with code `network_error`.
  @override
  Future<List<PlantInstance>> getAllPlants() async {
    try {
      final resp = await _client.get('/api/v1/plants');
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return (data['plants'] as List)
          .map((j) => PlantInstance.fromJson(j as Map<String, dynamic>))
          .toList();
    } on ApiException catch (e) {
      if (e.statusCode == 404) return [];
      rethrow;
    } catch (e) {
      throw ApiException.synthetic(0, 'network_error', e.toString());
    }
  }

  /// GET /api/v1/plants/{instanceId} — returns a single plant instance.
  ///
  /// Rethrows [ApiException] as-is (including 404 — callers handle not-found).
  /// Wraps non-[ApiException] OS-level errors as [ApiException] with code
  /// `network_error`.
  @override
  Future<PlantInstance> getPlantById(String instanceId) async {
    try {
      final resp = await _client.get('/api/v1/plants/$instanceId');
      return PlantInstance.fromJson(
          jsonDecode(resp.body) as Map<String, dynamic>);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException.synthetic(0, 'network_error', e.toString());
    }
  }
}
