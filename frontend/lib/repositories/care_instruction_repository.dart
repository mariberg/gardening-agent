import '../models/care_instruction.dart';

abstract class CareInstructionRepository {
  Future<List<CareInstruction>> getInstructionsForSpecies(String speciesId, {String? sourceTypeFilter});
  Future<List<CareInstruction>> getInstructionsForPlant(
      String instanceId, {String? sourceTypeFilter});

  /// Saves a new care instruction for [speciesId]. Instructions a user adds are
  /// private to their own garden (enforced by the backend).
  Future<CareInstruction> createInstruction({
    required String speciesId,
    required String title,
    required String body,
    required SourceType sourceType,
    String? sourceUrl,
  });
}
