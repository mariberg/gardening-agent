/// Property 5: PlantInstance JSON round-trip
///
/// **Validates: Requirements 20.2**
///
/// For ANY valid PlantInstance Dart object, serialising it to JSON via
/// [PlantInstance.toJson] and parsing the result back via
/// [PlantInstance.fromJson] MUST produce an object that equals the original.
///
/// This verifies that:
///   - No field is silently dropped during serialisation
///   - No type coercion occurs during deserialisation
///   - All nullable fields (nextWateringDate, aiInsightText) round-trip
///     correctly for both null and non-null cases
///   - DateTime fields are preserved exactly through ISO 8601 encoding
///   - PlantStatus enum round-trips through its snake_case JSON value
library;

import 'package:glados/glados.dart';

import 'package:garden_app/models/plant_instance.dart';

// ---------------------------------------------------------------------------
// Generators
// ---------------------------------------------------------------------------

/// Generates a non-empty alphanumeric string (IDs, labels, etc.).
final _nonEmptyStringGen = any.nonEmptyLetterOrDigits;

/// Generates a string that may be empty (for fields like emoji, location).
final _stringGen = any.letterOrDigits;

/// Generates one of the three valid [PlantStatus] values.
final _statusGen = any.choose([
  PlantStatus.thriving,
  PlantStatus.needsAttention,
  PlantStatus.alert,
]);

/// Generates a DateTime. Both local and UTC datetimes round-trip correctly
/// through ISO 8601 because [DateTime.toIso8601String] preserves the UTC flag.
final _dateTimeGen = any.dateTime;

/// Generates a nullable [DateTime] (null or a DateTime value).
final _nullableDateTimeGen = _dateTimeGen.nullable;

/// Generates a nullable non-empty string (for aiInsightText).
final _nullableStringGen = _nonEmptyStringGen.nullable;

/// Generator for a complete, arbitrary [PlantInstance].
///
/// Uses two [any.combine7] calls to work around the maximum arity limit, then
/// combines the two partial records into a [PlantInstance].
final Generator<PlantInstance> plantInstanceGen = any.combine2(
  // First 7 fields
  any.combine7(
    _nonEmptyStringGen, // instanceId
    _nonEmptyStringGen, // speciesId
    _nonEmptyStringGen, // nickname
    _stringGen, // emoji
    _stringGen, // gardenLocation
    _dateTimeGen, // plantedAt
    _statusGen, // status
    (instanceId, speciesId, nickname, emoji, gardenLocation, plantedAt, status) => (
      instanceId: instanceId,
      speciesId: speciesId,
      nickname: nickname,
      emoji: emoji,
      gardenLocation: gardenLocation,
      plantedAt: plantedAt,
      status: status,
    ),
  ),
  // Remaining 7 fields
  any.combine7(
    _stringGen, // statusLabel
    _nullableDateTimeGen, // nextWateringDate
    _stringGen, // sunRequirement
    _stringGen, // speciesCommonName
    _stringGen, // speciesLatinName
    _nullableStringGen, // aiInsightText
    _dateTimeGen, // updatedAt
    (statusLabel, nextWateringDate, sunRequirement, speciesCommonName,
            speciesLatinName, aiInsightText, updatedAt) =>
        (
      statusLabel: statusLabel,
      nextWateringDate: nextWateringDate,
      sunRequirement: sunRequirement,
      speciesCommonName: speciesCommonName,
      speciesLatinName: speciesLatinName,
      aiInsightText: aiInsightText,
      updatedAt: updatedAt,
    ),
  ),
  (partA, partB) => PlantInstance(
    instanceId: partA.instanceId,
    speciesId: partA.speciesId,
    nickname: partA.nickname,
    emoji: partA.emoji,
    gardenLocation: partA.gardenLocation,
    plantedAt: partA.plantedAt,
    status: partA.status,
    statusLabel: partB.statusLabel,
    nextWateringDate: partB.nextWateringDate,
    sunRequirement: partB.sunRequirement,
    speciesCommonName: partB.speciesCommonName,
    speciesLatinName: partB.speciesLatinName,
    aiInsightText: partB.aiInsightText,
    updatedAt: partB.updatedAt,
  ),
);

// ---------------------------------------------------------------------------
// Property tests
// ---------------------------------------------------------------------------

void main() {
  group('Property 5: PlantInstance JSON round-trip', () {
    // -----------------------------------------------------------------------
    // P5-A: Core round-trip identity — the main PBT property
    // -----------------------------------------------------------------------
    Glados(plantInstanceGen).test(
      'P5-A — fromJson(toJson(instance)) == instance for any PlantInstance',
      (instance) {
        final json = instance.toJson();
        final restored = PlantInstance.fromJson(json);
        expect(
          restored,
          equals(instance),
          reason:
              'PlantInstance.fromJson(instance.toJson()) must equal the original '
              'for every valid PlantInstance (Requirement 20.2)',
        );
      },
    );

    // -----------------------------------------------------------------------
    // P5-B: Null nullable fields round-trip correctly
    // -----------------------------------------------------------------------
    test(
      'P5-B — round-trip preserves null nextWateringDate and null aiInsightText',
      () {
        final instance = PlantInstance(
          instanceId: 'id-1',
          speciesId: 'sp-1',
          nickname: 'MyPlant',
          emoji: '🌿',
          gardenLocation: 'Balcony',
          plantedAt: DateTime(2023, 1, 1),
          status: PlantStatus.thriving,
          statusLabel: 'Thriving',
          nextWateringDate: null,
          sunRequirement: 'full_sun',
          speciesCommonName: 'Basil',
          speciesLatinName: 'Ocimum basilicum',
          aiInsightText: null,
          updatedAt: DateTime(2024, 6, 15),
        );

        final restored = PlantInstance.fromJson(instance.toJson());
        expect(restored, equals(instance));
        expect(restored.nextWateringDate, isNull);
        expect(restored.aiInsightText, isNull);
      },
    );

    // -----------------------------------------------------------------------
    // P5-C: Non-null nullable fields round-trip correctly
    // -----------------------------------------------------------------------
    test(
      'P5-C — round-trip preserves non-null nextWateringDate and aiInsightText',
      () {
        final watering = DateTime(2024, 7, 20, 8, 0, 0);
        final instance = PlantInstance(
          instanceId: 'id-2',
          speciesId: 'sp-2',
          nickname: 'Herb',
          emoji: '🌱',
          gardenLocation: 'Window',
          plantedAt: DateTime(2022, 3, 15),
          status: PlantStatus.needsAttention,
          statusLabel: 'Needs attention',
          nextWateringDate: watering,
          sunRequirement: 'partial_shade',
          speciesCommonName: 'Mint',
          speciesLatinName: 'Mentha',
          aiInsightText: 'Water more frequently in summer.',
          updatedAt: DateTime(2024, 7, 1),
        );

        final restored = PlantInstance.fromJson(instance.toJson());
        expect(restored, equals(instance));
        expect(restored.nextWateringDate, equals(watering));
        expect(
            restored.aiInsightText, equals('Water more frequently in summer.'));
      },
    );

    // -----------------------------------------------------------------------
    // P5-D: All three PlantStatus values round-trip through JSON
    // -----------------------------------------------------------------------
    for (final status in PlantStatus.values) {
      test(
        'P5-D — PlantStatus.$status round-trips through JSON',
        () {
          final instance = PlantInstance(
            instanceId: 'id-status',
            speciesId: 'sp-status',
            nickname: 'StatusPlant',
            emoji: '🌵',
            gardenLocation: 'Garden',
            plantedAt: DateTime(2021, 5, 10),
            status: status,
            statusLabel: status.name,
            nextWateringDate: null,
            sunRequirement: 'full_sun',
            speciesCommonName: 'Cactus',
            speciesLatinName: 'Cactaceae',
            aiInsightText: null,
            updatedAt: DateTime(2024, 1, 1),
          );

          final restored = PlantInstance.fromJson(instance.toJson());
          expect(restored.status, equals(status));
          expect(restored, equals(instance));
        },
      );
    }

    // -----------------------------------------------------------------------
    // P5-E: toJson produces expected snake_case keys
    // -----------------------------------------------------------------------
    test(
      'P5-E — toJson produces expected snake_case keys',
      () {
        final instance = PlantInstance(
          instanceId: 'inst-123',
          speciesId: 'sp-abc',
          nickname: 'Rosie',
          emoji: '🌹',
          gardenLocation: 'Patio',
          plantedAt: DateTime(2020, 4, 1),
          status: PlantStatus.thriving,
          statusLabel: 'Thriving',
          nextWateringDate: DateTime(2024, 8, 1),
          sunRequirement: 'full_sun',
          speciesCommonName: 'Rose',
          speciesLatinName: 'Rosa',
          aiInsightText: 'Looking great!',
          updatedAt: DateTime(2024, 7, 28),
        );

        final json = instance.toJson();
        expect(json.containsKey('instance_id'), isTrue);
        expect(json.containsKey('species_id'), isTrue);
        expect(json.containsKey('nickname'), isTrue);
        expect(json.containsKey('emoji'), isTrue);
        expect(json.containsKey('garden_location'), isTrue);
        expect(json.containsKey('planted_at'), isTrue);
        expect(json.containsKey('status'), isTrue);
        expect(json.containsKey('status_label'), isTrue);
        expect(json.containsKey('next_watering_date'), isTrue);
        expect(json.containsKey('sun_requirement'), isTrue);
        expect(json.containsKey('species_common_name'), isTrue);
        expect(json.containsKey('species_latin_name'), isTrue);
        expect(json.containsKey('ai_insight_text'), isTrue);
        expect(json.containsKey('updated_at'), isTrue);
      },
    );
  });
}
