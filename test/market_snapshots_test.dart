import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:encargalo/app/app_state.dart';
import 'package:encargalo/core/network/api_client.dart';
import 'package:encargalo/core/network/offline_snapshots.dart';
import 'package:encargalo/core/storage/local_database.dart';
import 'package:encargalo/core/storage/local_snapshot_store.dart';
import 'package:encargalo/core/widgets/common.dart';
import 'package:encargalo/features/marketplace/data/market_repository.dart';

class TestMarket extends MarketRepository {
  final String user;
  TestMarket(ApiClient api, {super.snapshots, this.user = 'u1'})
    : super(
        api,
        SupabaseClient(
          'https://fixture.invalid',
          'fixture',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );
  @override
  String get userId => user;
}

const orderRow = {
  'id': 'o1',
  'request_id': 'r1',
  'client_id': 'u1',
  'business_id': 'biz',
  'business_name': 'Taller Uno',
  'title': '30 polos',
  'conditions': 'Entrega en taller',
  'status': 'confirmed',
  'total_cents': 20000,
  'quantity': 30,
  'version': 3,
  'promised_date': '2099-12-01',
};

void main() {
  sqfliteFfiInit();
  late LocalDatabase local;
  late int status;
  late String body;
  DateTime? staleAt;
  var fresh = 0;
  late TestMarket market;

  ApiClient api() => ApiClient(
    baseUrl: 'https://fixture.invalid',
    publicKey: 'fixture',
    token: () async => 'fixture.token.value',
    client: MockClient((request) async => http.Response(body, status)),
  );

  setUp(() async {
    local = LocalDatabase(
      await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 2, onCreate: LocalDatabase.create),
      ),
    );
    status = 200;
    body = jsonEncode([orderRow]);
    staleAt = null;
    fresh = 0;
    market = TestMarket(
      api(),
      snapshots: OfflineSnapshots(
        LocalSnapshotStore(local),
        onStale: (at) => staleAt = at,
        onFresh: () => fresh++,
      ),
    );
  });
  tearDown(() => local.db.close());

  group('MarketRepository con copia local', () {
    test('Los pedidos ya descargados se consultan sin conexión', () async {
      expect((await market.orders(business: false)).single.title, '30 polos');
      market.invalidate();
      status = 503;
      body = '{}';
      final offline = await market.orders(business: false);
      expect(offline.single.id, 'o1');
      expect(staleAt, isNotNull);
      expect(fresh, 1);
    });

    test('El detalle de un pedido y las cotizaciones también', () async {
      await market.order('o1');
      body = jsonEncode([
        {
          'id': 'q1',
          'request_id': 'r1',
          'business_id': 'u1',
          'conditions': 'Entrega',
          'status': 'sent',
          'total_cents': 1000,
          'quantity': 1,
          'version': 1,
          'promised_date': '2099-11-20',
          'expires_at': '2099-11-18T04:59:00.000Z',
        },
      ]);
      await market.quotes();
      market.invalidate();
      status = 503;
      expect((await market.order('o1')).id, 'o1');
      expect((await market.quotes()).single.id, 'q1');
    });

    test('El historial de un pedido y el perfil del negocio se conservan', () async {
      body = jsonEncode([
        {'new_status': 'confirmed', 'created_at': '2026-11-25T10:00:00Z', 'actor_id': 'u1'},
      ]);
      await market.history('o1');
      body = jsonEncode([
        {'id': 'biz', 'role': 'negocio', 'name': 'Taller Uno', 'district': 'Castilla', 'description': '', 'categories': []},
      ]);
      await market.profile('biz');
      market.invalidate();
      status = 503;
      expect((await market.history('o1')).single['new_status'], 'confirmed');
      expect((await market.profile('biz')).name, 'Taller Uno');
    });

    test('Un rechazo del servidor no se reemplaza por la copia', () async {
      await market.orders(business: false);
      market.invalidate();
      status = 404;
      body = '{"message":"no existe"}';
      await expectLater(market.orders(business: false), throwsA(isA<ApiFailure>()));
      expect(staleAt, isNull);
    });

    test('Las solicitudes no entran en esta copia', () async {
      body = jsonEncode([]);
      await market.requests(business: false);
      market.invalidate();
      status = 503;
      body = '{}';
      await expectLater(market.requests(business: false), throwsA(isA<ApiFailure>()));
    });

    test('Cada cuenta lee solo sus copias', () async {
      await market.orders(business: false);
      final other = TestMarket(
        api(),
        user: 'u2',
        snapshots: OfflineSnapshots(LocalSnapshotStore(local)),
      );
      status = 503;
      body = '{}';
      await expectLater(other.orders(business: false), throwsA(isA<ApiFailure>()));
    });

    test('Sin copia configurada el comportamiento es el de siempre', () async {
      final plain = TestMarket(api());
      await plain.orders(business: false);
      plain.invalidate();
      status = 503;
      body = '{}';
      await expectLater(plain.orders(business: false), throwsA(isA<ApiFailure>()));
    });
  });

  group('Aviso de datos guardados', () {
    test('AppState recuerda desde cuándo se muestran datos guardados', () {
      final app = AppState();
      var notified = 0;
      app.addListener(() => notified++);
      final at = DateTime.utc(2026, 11, 25, 10);
      app.snapshotServed(at);
      expect(app.snapshotAt, at);
      app.snapshotServed(at);
      expect(notified, 1);
      app.snapshotFresh();
      expect(app.snapshotAt, isNull);
      app.snapshotFresh();
      expect(notified, 2);
    });

    testWidgets('OfflineNotice solo aparece con datos guardados', (tester) async {
      final app = AppState();
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: const MaterialApp(home: Scaffold(body: OfflineNotice())),
        ),
      );
      expect(find.textContaining('datos guardados'), findsNothing);
      app.snapshotServed(DateTime.utc(2026, 11, 25, 10, 30));
      await tester.pump();
      expect(find.textContaining('datos guardados'), findsOneWidget);
      app.snapshotFresh();
      await tester.pump();
      expect(find.textContaining('datos guardados'), findsNothing);
    });
  });
}
