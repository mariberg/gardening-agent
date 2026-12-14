import 'dart:convert';

import '../../models/plant_instance.dart';
import '../../models/species.dart';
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
        jsonDecode(resp.body) as Map<String, dynamic>,
      );
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException.synthetic(0, 'network_error', e.toString());
    }
  }

  /// GET /api/v1/species — the species catalogue for the add-plant picker.
  @override
  Future<List<Species>> getSpecies() async {
    try {
      final resp = await _client.get('/api/v1/species');
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return (data['species'] as List)
          .map((j) => Species.fromJson(j as Map<String, dynamic>))
          .toList();
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException.synthetic(0, 'network_error', e.toString());
    }
  }

  /// POST /api/v1/plants — adds a plant to the garden.
  ///
  /// Optional fields are only sent when provided. [plantedAt] is sent as a UTC
  /// instant.
  @override
  Future<PlantInstance> createPlant({
    required String speciesId,
    required String nickname,
    String? emoji,
    String? gardenLocation,
    DateTime? plantedAt,
  }) async {
    try {
      final resp = await _client.post(
        '/api/v1/plants',
        body: {
          'species_id': speciesId,
          'nickname': nickname,
          if (emoji != null && emoji.isNotEmpty) 'emoji': emoji,
          if (gardenLocation != null && gardenLocation.isNotEmpty)
            'garden_location': gardenLocation,
          if (plantedAt != null)
            'planted_at': plantedAt.toUtc().toIso8601String(),
        },
      );
      return PlantInstance.fromJson(
        jsonDecode(resp.body) as Map<String, dynamic>,
      );
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException.synthetic(0, 'network_error', e.toString());
    }
  }
}
