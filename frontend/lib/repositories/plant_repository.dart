import '../models/plant_instance.dart';
import '../models/species.dart';

abstract class PlantRepository {
  Future<PlantInstance> getPlantById(String instanceId);
  Future<List<PlantInstance>> getAllPlants();

  /// The species a user can pick from when adding a plant.
  Future<List<Species>> getSpecies();

  /// Adds a plant to the user's garden and returns it.
  Future<PlantInstance> createPlant({
    required String speciesId,
    required String nickname,
    String? emoji,
    String? gardenLocation,
    DateTime? plantedAt,
  });
}
