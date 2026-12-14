/// A plant species a user can add to their garden (from `GET /api/v1/species`).
class Species {
  final String speciesId;
  final String commonName;

  const Species({required this.speciesId, required this.commonName});

  factory Species.fromJson(Map<String, dynamic> json) => Species(
    speciesId: json['species_id'] as String,
    commonName: json['common_name'] as String,
  );
}
