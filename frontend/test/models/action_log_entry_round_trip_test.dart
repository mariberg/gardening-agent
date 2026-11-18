/// Property 6: ActionLogEntry JSON round-trip
///
/// **Validates: Requirements 20.3**
///
/// For ANY valid ActionLogEntry Dart object, serialising it to JSON via
/// [ActionLogEntry.toJson] and parsing the result back via
/// [ActionLogEntry.fromJson] MUST produce an object that equals the original.
///
/// This verifies that:
///   - No field is silently dropped during serialisation
///   - No type coercion occurs during deserialisation
///   - All nullable fields (severity, notes, title) round-trip correctly
///     for both null and non-null cases
///   - DateTime fields are preserved exactly through ISO 8601 encoding
///   - All enum fields (ActionType, LoggedBy, Severity) round-trip through
///     their snake_case JSON representations
///   - imageRefs list round-trips correctly for both empty and non-empty lists
library;

import 'package:glados/glados.dart';

import 'package:garden_app/models/action_log_entry.dart';

// ---------------------------------------------------------------------------
// Generators
// ---------------------------------------------------------------------------

/// Generates a non-empty alphanumeric string (IDs, text fields).
final _nonEmptyStringGen = any.nonEmptyLetterOrDigits;

/// Generates a nullable non-empty string (for title, notes).
final _nullableStringGen = _nonEmptyStringGen.nullable;

/// Generates one of the valid [ActionType] enum values.
final _actionTypeGen = any.choose([
  ActionType.watered,
  ActionType.pruned,
  ActionType.fertilised,
  ActionType.issueFound,
  ActionType.repotted,
  ActionType.other,
]);

/// Generates one of the valid [LoggedBy] enum values.
final _loggedByGen = any.choose([
  LoggedBy.user,
  LoggedBy.agent,
]);

/// Generates one of the valid [Severity] enum values.
final _severityGen = any.choose([
  Severity.mild,
  Severity.moderate,
  Severity.severe,
]);

/// Generates a nullable [Severity] (null or one of the valid values).
final _nullableSeverityGen = _severityGen.nullable;

/// Generates a DateTime. Both local and UTC datetimes round-trip correctly
/// through ISO 8601 because [DateTime.toIso8601String] preserves the UTC flag.
final _dateTimeGen = any.dateTime;

/// Generates a list of non-empty strings for imageRefs (may be empty).
final Generator<List<String>> _imageRefsGen =
    any.list<String>(_nonEmptyStringGen);

/// Generates a boolean value for isDraft.
final _boolGen = any.bool;

// ---------------------------------------------------------------------------
// Intermediate record types for combining generators
// ---------------------------------------------------------------------------

typedef _PartA = ({
  String actionId,
  String instanceId,
  ActionType actionType,
  String? title,
  String? notes,
  Severity? severity,
  LoggedBy loggedBy,
});

typedef _PartB = ({
  List<String> imageRefs,
  DateTime occurredAt,
  bool isDraft,
});

/// Generator for a complete, arbitrary [ActionLogEntry].
///
/// Uses [any.combine7] and [any.combine3] to cover all 10 fields, working
/// within the maximum arity limit of glados combinators.
final Generator<ActionLogEntry> actionLogEntryGen = any.combine2<_PartA, _PartB, ActionLogEntry>(
  // First 7 fields
  any.combine7<String, String, ActionType, String?, String?, Severity?, LoggedBy, _PartA>(
    _nonEmptyStringGen, // actionId
    _nonEmptyStringGen, // instanceId
    _actionTypeGen, // actionType
    _nullableStringGen, // title
    _nullableStringGen, // notes
    _nullableSeverityGen, // severity
    _loggedByGen, // loggedBy
    (actionId, instanceId, actionType, title, notes, severity, loggedBy) => (
      actionId: actionId,
      instanceId: instanceId,
      actionType: actionType,
      title: title,
      notes: notes,
      severity: severity,
      loggedBy: loggedBy,
    ),
  ),
  // Remaining 3 fields
  any.combine3<List<String>, DateTime, bool, _PartB>(
    _imageRefsGen, // imageRefs
    _dateTimeGen, // occurredAt
    _boolGen, // isDraft
    (imageRefs, occurredAt, isDraft) => (
      imageRefs: imageRefs,
      occurredAt: occurredAt,
      isDraft: isDraft,
    ),
  ),
  (partA, partB) => ActionLogEntry(
    actionId: partA.actionId,
    instanceId: partA.instanceId,
    actionType: partA.actionType,
    title: partA.title,
    notes: partA.notes,
    severity: partA.severity,
    loggedBy: partA.loggedBy,
    imageRefs: partB.imageRefs,
    occurredAt: partB.occurredAt,
    isDraft: partB.isDraft,
  ),
);

// ---------------------------------------------------------------------------
// Property tests
// ---------------------------------------------------------------------------

void main() {
  group('Property 6: ActionLogEntry JSON round-trip', () {
    // -----------------------------------------------------------------------
    // P6-A: Core round-trip identity — the main PBT property
    // -----------------------------------------------------------------------
    Glados(actionLogEntryGen).test(
      'P6-A — fromJson(toJson(entry)) == entry for any ActionLogEntry',
      (entry) {
        final json = entry.toJson();
        final restored = ActionLogEntry.fromJson(json);
        expect(
          restored,
          equals(entry),
          reason:
              'ActionLogEntry.fromJson(entry.toJson()) must equal the original '
              'for every valid ActionLogEntry (Requirement 20.3)',
        );
      },
    );

    // -----------------------------------------------------------------------
    // P6-B: Null nullable fields round-trip correctly
    // -----------------------------------------------------------------------
    test(
      'P6-B — round-trip preserves null severity, null notes, and null title',
      () {
        final entry = ActionLogEntry(
          actionId: 'action-1',
          instanceId: 'inst-1',
          actionType: ActionType.watered,
          title: null,
          notes: null,
          severity: null,
          loggedBy: LoggedBy.user,
          imageRefs: const [],
          occurredAt: DateTime(2024, 6, 15, 10, 30),
          isDraft: false,
        );

        final restored = ActionLogEntry.fromJson(entry.toJson());
        expect(restored, equals(entry));
        expect(restored.severity, isNull);
        expect(restored.notes, isNull);
        expect(restored.title, isNull);
      },
    );

    // -----------------------------------------------------------------------
    // P6-C: Non-null nullable fields round-trip correctly
    // -----------------------------------------------------------------------
    test(
      'P6-C — round-trip preserves non-null severity, notes, and title',
      () {
        final entry = ActionLogEntry(
          actionId: 'action-2',
          instanceId: 'inst-2',
          actionType: ActionType.issueFound,
          title: 'Yellow leaves',
          notes: 'Bottom leaves turning yellow',
          severity: Severity.moderate,
          loggedBy: LoggedBy.agent,
          imageRefs: const ['img-1', 'img-2'],
          occurredAt: DateTime(2024, 7, 1, 9, 0),
          isDraft: true,
        );

        final restored = ActionLogEntry.fromJson(entry.toJson());
        expect(restored, equals(entry));
        expect(restored.severity, equals(Severity.moderate));
        expect(restored.notes, equals('Bottom leaves turning yellow'));
        expect(restored.title, equals('Yellow leaves'));
      },
    );

    // -----------------------------------------------------------------------
    // P6-D: All ActionType enum values round-trip through JSON
    // -----------------------------------------------------------------------
    for (final actionType in ActionType.values) {
      test(
        'P6-D — ActionType.$actionType round-trips through JSON',
        () {
          final entry = ActionLogEntry(
            actionId: 'action-type-test',
            instanceId: 'inst-type',
            actionType: actionType,
            loggedBy: LoggedBy.user,
            occurredAt: DateTime(2024, 1, 1),
            isDraft: false,
          );

          final restored = ActionLogEntry.fromJson(entry.toJson());
          expect(restored.actionType, equals(actionType));
          expect(restored, equals(entry));
        },
      );
    }

    // -----------------------------------------------------------------------
    // P6-E: All LoggedBy enum values round-trip through JSON
    // -----------------------------------------------------------------------
    for (final loggedBy in LoggedBy.values) {
      test(
        'P6-E — LoggedBy.$loggedBy round-trips through JSON',
        () {
          final entry = ActionLogEntry(
            actionId: 'logged-by-test',
            instanceId: 'inst-logged',
            actionType: ActionType.watered,
            loggedBy: loggedBy,
            occurredAt: DateTime(2024, 2, 1),
            isDraft: false,
          );

          final restored = ActionLogEntry.fromJson(entry.toJson());
          expect(restored.loggedBy, equals(loggedBy));
          expect(restored, equals(entry));
        },
      );
    }

    // -----------------------------------------------------------------------
    // P6-F: All Severity enum values round-trip through JSON
    // -----------------------------------------------------------------------
    for (final severity in Severity.values) {
      test(
        'P6-F — Severity.$severity round-trips through JSON',
        () {
          final entry = ActionLogEntry(
            actionId: 'severity-test',
            instanceId: 'inst-severity',
            actionType: ActionType.issueFound,
            severity: severity,
            loggedBy: LoggedBy.agent,
            occurredAt: DateTime(2024, 3, 1),
            isDraft: false,
          );

          final restored = ActionLogEntry.fromJson(entry.toJson());
          expect(restored.severity, equals(severity));
          expect(restored, equals(entry));
        },
      );
    }

    // -----------------------------------------------------------------------
    // P6-G: Non-empty imageRefs list round-trips correctly
    // -----------------------------------------------------------------------
    test(
      'P6-G — round-trip preserves non-empty imageRefs list',
      () {
        final entry = ActionLogEntry(
          actionId: 'action-imgs',
          instanceId: 'inst-imgs',
          actionType: ActionType.issueFound,
          loggedBy: LoggedBy.user,
          imageRefs: const ['ref-a', 'ref-b', 'ref-c'],
          occurredAt: DateTime(2024, 5, 10),
          isDraft: false,
        );

        final restored = ActionLogEntry.fromJson(entry.toJson());
        expect(restored, equals(entry));
        expect(restored.imageRefs, equals(['ref-a', 'ref-b', 'ref-c']));
      },
    );

    // -----------------------------------------------------------------------
    // P6-H: toJson produces expected snake_case keys
    // -----------------------------------------------------------------------
    test(
      'P6-H — toJson produces expected snake_case keys',
      () {
        final entry = ActionLogEntry(
          actionId: 'action-keys',
          instanceId: 'inst-keys',
          actionType: ActionType.pruned,
          title: 'Spring pruning',
          notes: 'Removed dead branches',
          severity: Severity.mild,
          loggedBy: LoggedBy.user,
          imageRefs: const ['img-key'],
          occurredAt: DateTime(2024, 4, 20, 14, 0),
          isDraft: false,
        );

        final json = entry.toJson();
        expect(json.containsKey('action_id'), isTrue);
        expect(json.containsKey('instance_id'), isTrue);
        expect(json.containsKey('action_type'), isTrue);
        expect(json.containsKey('title'), isTrue);
        expect(json.containsKey('notes'), isTrue);
        expect(json.containsKey('severity'), isTrue);
        expect(json.containsKey('logged_by'), isTrue);
        expect(json.containsKey('image_refs'), isTrue);
        expect(json.containsKey('occurred_at'), isTrue);
        expect(json.containsKey('is_draft'), isTrue);
      },
    );
  });
}
