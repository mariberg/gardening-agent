import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/garden_location.dart';

/// Holds the garden location chosen on the sign-up form until the account has
/// been confirmed and signed in.
///
/// A new account has no garden until its first sign-in, and the user has to
/// leave the app to fetch the emailed code, so the location is kept on the
/// device (keyed by email) and sent to the backend once the garden exists.
abstract class PendingLocationStore {
  Future<void> save(String email, GardenLocation location);
  Future<GardenLocation?> read(String email);
  Future<void> clear(String email);
}

/// [FlutterSecureStorage]-backed implementation.
class SecurePendingLocationStore implements PendingLocationStore {
  SecurePendingLocationStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static String _key(String email) =>
      'signup.pending_location.${email.trim().toLowerCase()}';

  @override
  Future<void> save(String email, GardenLocation location) =>
      _storage.write(key: _key(email), value: jsonEncode(location.toJson()));

  @override
  Future<GardenLocation?> read(String email) async {
    final raw = await _storage.read(key: _key(email));
    if (raw == null) return null;
    try {
      return GardenLocation.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // Corrupt entry: drop it rather than failing every sign-in.
      await clear(email);
      return null;
    }
  }

  @override
  Future<void> clear(String email) => _storage.delete(key: _key(email));
}

/// In-memory implementation for tests.
class MemoryPendingLocationStore implements PendingLocationStore {
  final Map<String, GardenLocation> _entries = {};

  static String _key(String email) => email.trim().toLowerCase();

  @override
  Future<void> save(String email, GardenLocation location) async =>
      _entries[_key(email)] = location;

  @override
  Future<GardenLocation?> read(String email) async => _entries[_key(email)];

  @override
  Future<void> clear(String email) async => _entries.remove(_key(email));
}
