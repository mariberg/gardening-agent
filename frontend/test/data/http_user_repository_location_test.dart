import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/auth/auth_service.dart';
import 'package:garden_app/data/http/http_user_repository.dart';
import 'package:garden_app/models/garden_location.dart';
import 'package:garden_app/network/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _StubAuthService implements AuthService {
  @override
  Future<String> getValidIdToken() async => 'test-token';
  @override
  Future<void> signOut() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('updateLocation PATCHes latitude, longitude and city', () async {
    final requests = <http.Request>[];
    final auth = _StubAuthService();
    final repo = HttpUserRepository(
      ApiClient(
        authService: auth,
        baseUrl: 'https://api.example.com',
        httpClient: MockClient((req) async {
          requests.add(req);
          return http.Response(
            jsonEncode({
              'user_id': 'u-1',
              'name': 'Nina',
              'email': 'nina@example.com',
              'location': {
                'latitude': 51.5,
                'longitude': -0.12,
                'city': 'London, England, United Kingdom',
              },
              'created_at': '2025-06-01T00:00:00+00:00',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
      auth,
    );

    final profile = await repo.updateLocation(
      const GardenLocation(
        latitude: 51.5,
        longitude: -0.12,
        label: 'London, England, United Kingdom',
      ),
    );

    expect(requests.single.method, 'PATCH');
    expect(requests.single.url.path, '/api/v1/users/me');
    expect(jsonDecode(requests.single.body), {
      'location': {
        'latitude': 51.5,
        'longitude': -0.12,
        'city': 'London, England, United Kingdom',
      },
    });
    expect(profile.location, 'London, England, United Kingdom');
  });
}
