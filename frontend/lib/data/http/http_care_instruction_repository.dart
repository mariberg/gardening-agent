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

  /// POST /api/v1/care-instructions
  ///
  /// The backend stores the instruction against the caller's garden, so it is
  /// only visible to them.
  @override
  Future<CareInstruction> createInstruction({
    required String speciesId,
    required String title,
    required String body,
    required SourceType sourceType,
    String? sourceUrl,
  }) async {
    try {
      final resp = await _client.post(
        '/api/v1/care-instructions',
        body: {
          'species_id': speciesId,
          'scope': 'species',
          'title': title,
          'body': body,
          'source_type': sourceType.name,
          if (sourceUrl != null) 'source_url': sourceUrl,
        },
      );
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return CareInstruction(
        instructionId: data['instruction_id'] as String,
        speciesId: speciesId,
        title: title,
        body: body,
        sourceType: sourceType,
        sourceUrl: sourceUrl,
        aiVerified: data['ai_verified'] as bool? ?? false,
        aiConfidence: (data['ai_confidence'] as num?)?.toDouble(),
        submittedByLabel: 'Added by you',
      );
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(0, ApiError.synthetic('network_error', e.toString()));
    }
  }
}
