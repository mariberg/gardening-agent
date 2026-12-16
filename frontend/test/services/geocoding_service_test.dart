import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:garden_app/models/garden_location.dart';
import 'package:garden_app/services/geocoding_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

OpenMeteoGeocodingService _service(
  http.Response Function(http.Request) respond, {
  List<http.Request>? requests,
}) => OpenMeteoGeocodingService(
  client: MockClient((req) async {
    requests?.add(req);
    return respond(req);
  }),
);

void main() {
  test('searches Open-Meteo and maps results to labelled locations', () async {
    final requests = <http.Request>[];
    final service = _service(
      (_) => http.Response(
        jsonEncode({
          'results': [
            {
              'name': 'London',
              'latitude': 51.50853,
              'longitude': -0.12574,
              'country': 'United Kingdom',
              'admin1': 'England',
            },
            {
              'name': 'Singapore',
              'latitude': 1.28967,
              'longitude': 103.85007,
              'country': 'Singapore',
              'admin1': 'Singapore',
            },
            // Unusable entries are skipped.
            {'name': 'Nowhere'},
          ],
        }),
        200,
      ),
      requests: requests,
    );

    final places = await service.search('  London ');

    expect(requests.single.url.host, 'geocoding-api.open-meteo.com');
    expect(requests.single.url.path, '/v1/search');
    expect(requests.single.url.queryParameters['name'], 'London');
    expect(places, [
      const GardenLocation(
        latitude: 51.50853,
        longitude: -0.12574,
        label: 'London, England, United Kingdom',
      ),
      const GardenLocation(
        latitude: 1.28967,
        longitude: 103.85007,
        label: 'Singapore',
      ),
    ]);
  });

  test('no "results" key means no matches', () async {
    final service = _service(
      (_) => http.Response('{"generationtime_ms":1}', 200),
    );
    expect(await service.search('zzzzzz'), isEmpty);
  });

  test('a blank query makes no request', () async {
    final requests = <http.Request>[];
    final service = _service(
      (_) => http.Response('{}', 200),
      requests: requests,
    );
    expect(await service.search('   '), isEmpty);
    expect(requests, isEmpty);
  });

  test('server errors and bad bodies become GeocodingException', () async {
    await expectLater(
      _service((_) => http.Response('oops', 500)).search('London'),
      throwsA(isA<GeocodingException>()),
    );
    await expectLater(
      _service((_) => http.Response('not json', 200)).search('London'),
      throwsA(isA<GeocodingException>()),
    );
  });
}
