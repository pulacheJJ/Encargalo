import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:encargalo/core/network/api_client.dart';
import 'package:encargalo/core/storage/local_database.dart';
import 'package:encargalo/features/locations/data/cloud_place_repository.dart';
import 'package:encargalo/features/locations/data/photon_places.dart';

Map<String, dynamic> feature({String country = 'PE', double lat = -5.1971}) => {
  'geometry': {
    'type': 'Point',
    'coordinates': [-80.6266, lat],
  },
  'properties': {
    'osm_type': 'W',
    'osm_id': 123,
    'name': 'Plaza Mayor de Piura',
    'city': 'Piura',
    'countrycode': country,
    'country': 'Perú',
  },
};
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late LocalDatabase local;
  late ApiClient api;
  late MockClient provider;
  late CloudPlaceRepository repository;
  late int permits, lookups, gateStatus;
  late String providerUrl;
  setUp(() async {
    local = LocalDatabase(
      await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: LocalDatabase.create,
        ),
      ),
    );
    permits = 0;
    lookups = 0;
    gateStatus = 200;
    providerUrl = 'https://photon.komoot.io/api/?q=Plaza';
    api = ApiClient(
      baseUrl: 'https://test.invalid',
      publicKey: 'fixture-public',
      token:
          () async =>
              'fixture.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'owner'})))}.fixture',
      client: MockClient((request) async {
        permits++;
        expect(request.url.queryParameters['mode'], 'place_access');
        expect(request.headers['Authorization'], isNotEmpty);
        return http.Response(
          jsonEncode({'provider_url': providerUrl}),
          gateStatus,
        );
      }),
    );
    provider = MockClient((request) async {
      lookups++;
      expect(
        request.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('authorization')),
      );
      expect(
        request.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('apikey')),
      );
      expect(request.headers['User-Agent'], contains('Encargalo-UNP'));
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'features': [feature()],
          }),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    repository = CloudPlaceRepository(
      api,
      local,
      'owner',
      providerClient: provider,
    );
  });
  tearDown(() async {
    api.close();
    provider.close();
    await local.db.close();
  });
  test(
    'Consulta directa autorizada: sin JWT ni apikey enviados a Photon y caché solo en memoria',
    () async {
      final rows = await repository.search('Plaza Mayor de Piura');
      expect(rows.single.name, 'Plaza Mayor de Piura');
      expect(rows.single.address, contains('Perú'));
      expect(
        (await repository.search('Plaza Mayor de Piura')).single.latitude,
        rows.single.latitude,
      );
      expect(permits, 1);
      expect(lookups, 1);
    },
  );
  test(
    'Una compuerta saturada no provoca ninguna petición al proveedor',
    () async {
      gateStatus = 429;
      await expectLater(
        repository.search('Plaza Mayor'),
        throwsA(isA<ApiFailure>()),
      );
      expect(lookups, 0);
    },
  );
  test('Una búsqueda demasiado corta no sale del dispositivo', () async {
    await expectLater(repository.search('ab'), throwsFormatException);
    expect(permits, 0);
    expect(lookups, 0);
  });
  test(
    'La autorización no permite conexiones inseguras al proveedor',
    () async {
      providerUrl = 'http://provider.invalid/api';
      await expectLater(
        repository.search('Plaza Mayor'),
        throwsFormatException,
      );
      expect(lookups, 0);
    },
  );
  test(
    'Normalización descarta países ajenos, puntos inválidos y duplicados',
    () {
      final rows = photonPlaces({
        'features': [
          feature(),
          feature(),
          feature(country: 'EC'),
          feature(lat: 40),
          null,
        ],
      });
      expect(rows.length, 1);
      expect(photonPlaces({'features': []}), isEmpty);
      expect(() => photonPlaces({'wrong': []}), throwsFormatException);
    },
  );
  test('El transporte inverso conserva el contrato de lugar cercano', () async {
    final row = await repository.reverse(-5.19715, -80.62665);
    expect(row!.name, 'Plaza Mayor de Piura');
    expect(permits, 1);
    expect(lookups, 1);
  });
}
