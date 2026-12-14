import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/garden_location.dart';

/// Turns a place name typed by the user into coordinates.
abstract class GeocodingService {
  /// Returns matching places, best match first. Empty when nothing matches.
  /// Throws [GeocodingException] when the lookup itself fails.
  Future<List<GardenLocation>> search(String query);
}

/// A lookup failure with a message that is safe to show to the user.
class GeocodingException implements Exception {
  final String message;
  const GeocodingException(this.message);

  @override
  String toString() => 'GeocodingException: $message';
}

/// [GeocodingService] backed by the free Open-Meteo geocoding API (no key).
/// Open-Meteo is also the weather provider the backend agent uses, so the
/// coordinates line up with the place the forecast is for.
class OpenMeteoGeocodingService implements GeocodingService {
  OpenMeteoGeocodingService({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  static const _timeout = Duration(seconds: 10);

  @override
  Future<List<GardenLocation>> search(String query) async {
    final name = query.trim();
    if (name.isEmpty) return const [];

    final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
      'name': name,
      'count': '5',
      'language': 'en',
      'format': 'json',
    });

    final http.Response response;
    try {
      response = await _client.get(uri).timeout(_timeout);
    } on TimeoutException {
      throw const GeocodingException(
        'The location search is taking too long. Please try again.',
      );
    } catch (_) {
      throw const GeocodingException(
        'Could not search for that place. Check your connection and try again.',
      );
    }
    if (response.statusCode != 200) {
      throw const GeocodingException(
        'Could not search for that place. Please try again.',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      throw const GeocodingException(
        'Could not search for that place. Please try again.',
      );
    }
    // No matches: Open-Meteo omits the "results" key entirely.
    final results = decoded is Map ? decoded['results'] : null;
    if (results is! List) return const [];

    final places = <GardenLocation>[];
    for (final r in results) {
      if (r is! Map) continue;
      final lat = r['latitude'];
      final lon = r['longitude'];
      final placeName = r['name'];
      if (lat is! num || lon is! num || placeName is! String) continue;
      places.add(
        GardenLocation(
          latitude: lat.toDouble(),
          longitude: lon.toDouble(),
          label: _label(placeName, r['admin1'], r['country']),
        ),
      );
    }
    return places;
  }

  /// "London, England, United Kingdom". Skips missing parts and a region that
  /// just repeats the place name (e.g. "Singapore, Singapore").
  static String _label(String name, Object? admin1, Object? country) {
    final parts = <String>[name];
    for (final part in [admin1, country]) {
      if (part is String && part.isNotEmpty && !parts.contains(part)) {
        parts.add(part);
      }
    }
    return parts.join(', ');
  }
}
