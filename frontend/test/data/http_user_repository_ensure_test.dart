/// Tests for [HttpUserRepository.ensureProfile] and tolerant profile parsing.
library;

import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:garden_app/auth/auth_service.dart';
import 'package:garden_app/data/http/http_user_repository.dart';
import 'package:garden_app/models/user_profile.dart';
import 'package:garden_app/network/api_client.dart';

class _StubAuthService implements AuthService {
  @override
  Future<String> getValidIdToken() async => 'test-token';
  @override
  Future<void> signOut() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('ensureProfile POSTs /api/v1/users/me and parses the profile', () async {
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
              'location': {'latitude': null, 'longitude': null},
              'created_at': '2025-06-01T00:00:00+00:00',
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
      auth,
    );

    final profile = await repo.ensureProfile();

    expect(requests.single.method, 'POST');
    expect(requests.single.url.path, '/api/v1/users/me');
    expect(profile.userId, 'u-1');
    expect(profile.name, 'Nina');
    expect(profile.location, '');
  });

  test('a profile with no name or email still parses', () {
    final profile = UserProfile.fromJson({
      'user_id': 'u-2',
      'name': null,
      'email': null,
      'location': {'latitude': null, 'longitude': null},
      'created_at': '2025-06-01T00:00:00+00:00',
    });

    expect(profile.name, '');
    expect(profile.email, '');
  });
}
