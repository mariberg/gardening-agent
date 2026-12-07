import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/models/plant_instance.dart';

void main() {
  test('parses the API shape (planted_at, species_common_name)', () {
    final p = PlantInstance.fromJson({
      'instance_id': 'p-1',
      'species_id': 'plant#grapevine',
      'nickname': 'Backyard Vine',
      'emoji': '🍇',
      'species_common_name': 'Grapevine',
      'species_latin_name': 'Vitis vinifera',
      'garden_location': 'South fence',
      'planted_at': '2025-01-05T09:00:00+00:00',
      'status': 'needs_attention',
      'status_label': 'Needs attention',
      'next_watering_date': '2026-12-07',
      'sun_requirement': 'full sun',
      'updated_at': '2026-11-30T08:00:00+00:00',
    });
    expect(p.speciesCommonName, 'Grapevine');
    expect(p.plantedAt.year, 2025);
    expect(p.toJson()['planted_at'], isNotNull);
    expect(p.toJson()['species_common_name'], 'Grapevine');
  });
}
