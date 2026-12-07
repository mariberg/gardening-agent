import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/models/user_profile.dart';

Map<String, dynamic> _json(Object? location) => {
      'user_id': 'u-1',
      'name': 'Alice',
      'email': 'alice@example.com',
      'location': location,
      'created_at': '2025-01-01T00:00:00Z',
    };

void main() {
  group('UserProfile.fromJson location', () {
    test('accepts a plain string', () {
      expect(UserProfile.fromJson(_json('London, UK')).location, 'London, UK');
    });

    test('uses the city from the API location object', () {
      final p = UserProfile.fromJson(
          _json({'latitude': 51.5, 'longitude': -0.1, 'city': 'London'}));
      expect(p.location, 'London');
    });

    test('falls back to coordinates when there is no city', () {
      final p =
          UserProfile.fromJson(_json({'latitude': 51.5074, 'longitude': -0.1}));
      expect(p.location, '51.51, -0.10');
    });

    test('is empty when the garden has no location', () {
      final p = UserProfile.fromJson(
          _json({'latitude': null, 'longitude': null}));
      expect(p.location, '');
      expect(UserProfile.fromJson(_json(null)).location, '');
    });
  });
}
