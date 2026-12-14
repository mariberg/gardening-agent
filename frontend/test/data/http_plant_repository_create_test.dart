/// Tests for [HttpPlantRepository.getSpecies] and [HttpPlantRepository.createPlant].
library;

import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:garden_app/auth/auth_service.dart';
import 'package:garden_app/data/http/http_plant_repository.dart';
import 'package:garden_app/network/api_client.dart';

class _StubAuthService implements AuthService {
  @override
  Future<String> getValidIdToken() async => 'test-token';
  @override
  Future<void> signOut() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

http.Response _json(int status, Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

Map<String, dynamic> _plantJson({String? emoji, String? location}) => {
      'instance_id': 'i-1',
      'species_id': 'plant#rose',
      'nickname': 'Rosie',
      'emoji': emoji,
      'species_common_name': 'Rose',
      'species_latin_name': 'Rosa',
      'garden_location': location,
      'planted_at': '2025-06-01T00:00:00+00:00',
      'status': 'thriving',
      'status_label': 'Thriving',
      'next_watering_date': null,
      'sun_requirement': 'full sun',
      'updated_at': '2025-06-01T00:00:00+00:00',
    };

void main() {
  late List<http.Request> requests;

  HttpPlantRepository makeRepo(
      Future<http.Response> Function(http.Request) handler) {
    requests = [];
    return HttpPlantRepository(ApiClient(
      authService: _StubAuthService(),
      baseUrl: 'https://api.example.com',
      httpClient: MockClient((req) {
        requests.add(req);
        return handler(req);
      }),
    ));
  }

  test('getSpecies parses the species list', () async {
    final repo = makeRepo((_) async => _json(200, {
          'species': [
            {'species_id': 'plant#mint', 'common_name': 'Mint'},
            {'species_id': 'plant#rose', 'common_name': 'Rose'},
          ],
        }));

    final species = await repo.getSpecies();

    expect(requests.single.method, 'GET');
    expect(requests.single.url.path, '/api/v1/species');
    expect(species.map((s) => s.speciesId), ['plant#mint', 'plant#rose']);
    expect(species.first.commonName, 'Mint');
  });

  test('createPlant POSTs the given fields and parses the new plant', () async {
    final repo = makeRepo(
        (_) async => _json(201, _plantJson(emoji: '🌹', location: 'Front bed')));

    final plant = await repo.createPlant(
      speciesId: 'plant#rose',
      nickname: 'Rosie',
      emoji: '🌹',
      gardenLocation: 'Front bed',
      plantedAt: DateTime.utc(2025, 6, 1),
    );

    expect(requests.single.method, 'POST');
    expect(requests.single.url.path, '/api/v1/plants');
    final sent = jsonDecode(requests.single.body) as Map<String, dynamic>;
    expect(sent['species_id'], 'plant#rose');
    expect(sent['nickname'], 'Rosie');
    expect(sent['emoji'], '🌹');
    expect(sent['garden_location'], 'Front bed');
    expect(sent['planted_at'], '2025-06-01T00:00:00.000Z');
    expect(plant.instanceId, 'i-1');
    expect(plant.nickname, 'Rosie');
  });

  test('createPlant omits empty optional fields', () async {
    final repo = makeRepo((_) async => _json(201, _plantJson()));

    await repo.createPlant(
      speciesId: 'plant#rose',
      nickname: 'Rosie',
      emoji: '',
      gardenLocation: '',
    );

    final sent = jsonDecode(requests.single.body) as Map<String, dynamic>;
    expect(sent.keys.toSet(), {'species_id', 'nickname'});
  });

  test('a plant with no emoji or location still parses', () async {
    final repo = makeRepo((_) async => _json(201, _plantJson()));

    final plant =
        await repo.createPlant(speciesId: 'plant#rose', nickname: 'Rosie');

    expect(plant.emoji, '🌱');
    expect(plant.gardenLocation, '');
  });

  test('createPlant propagates API errors', () async {
    final repo = makeRepo((_) async =>
        _json(404, {'error': 'not_found', 'message': 'Unknown species'}));

    expect(
      () => repo.createPlant(speciesId: 'plant#nope', nickname: 'X'),
      throwsA(isA<ApiException>()),
    );
  });
}
