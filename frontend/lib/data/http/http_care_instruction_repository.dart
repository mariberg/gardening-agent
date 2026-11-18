import 'dart:convert';

import '../../models/care_instruction.dart';
import '../../network/api_client.dart';
import '../../repositories/care_instruction_repository.dart';

class HttpCareInstructionRepository implements CareInstructionRepository {
  final ApiClient _client;

  HttpCareInstructionRepository(this._client);

  /// No per-species endpoint exists in the API — returns an empty list.
  ///
  /// Requirements 10.1, 10.3
  @override
  Future<List<CareInstruction>> getInstructionsForSpecies(
    String speciesId, {
    String? sourceTypeFilter,
  }) async {
    return [];
  }

  /// GET /api/v1/plants/{instanceId}/care-instructions
  ///
  /// Appends `?source_type=...` when [sourceTypeFilter] is provided.
  /// Returns `[]` on 404 (plant has no care instructions yet).
  ///
  /// Requirements 4.4, 10.1, 10.2, 10.3
  @override
  Future<List<CareInstruction>> getInstructionsForPlant(
    String instanceId, {
    String? sourceTypeFilter,
  }) async {
    try {
      final query =
          sourceTypeFilter != null ? '?source_type=$sourceTypeFilter' : '';
      final resp = await _client
          .get('/api/v1/plants/$instanceId/care-instructions$query');
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return (data['instructions'] as List)
          .map((j) => CareInstruction.fromJson(j as Map<String, dynamic>))
          .toList();
    } on ApiException catch (e) {
      if (e.statusCode == 404) return [];
      rethrow;
    }
  }
}
