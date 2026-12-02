import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:encargalo/app/app_state.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/core/network/api_client.dart';
import 'package:encargalo/core/storage/local_database.dart';
import 'package:encargalo/features/marketplace/data/market_repository.dart';
import 'package:encargalo/features/marketplace/presentation/market_screens.dart';

// Wiring of the order and quote screens: which reads reach the cloud and what
// is painted with the answer. The default Material theme is enough for this.

class _Market extends MarketRepository {
  _Market(ApiClient api)
    : super(
        api,
        SupabaseClient(
          'https://fixture.invalid',
          'fixture',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );
  @override
  String get userId => 'client';
}

Json _order(int i) => {
  'id': 'o$i',
  'request_id': 'r1',
  'client_id': 'client',
  'business_id': 'biz',
  'business_name': 'Taller Uno',
  'title': 'Pedido $i',
  'conditions': 'Entrega en taller',
  'status': 'confirmed',
  'total_cents': 20000,
  'quantity': 30,
  'version': 3,
  'promised_date': '2099-12-01',
};

Json _quote(int i) => {
  'id': 'q$i',
  'request_id': 'r1',
  'business_id': 'biz',
  'conditions': 'Condiciones $i',
  'status': 'sent',
  'total_cents': 1000,
  'quantity': 1,
  'version': 1,
  'promised_date': '2099-11-20',
  'expires_at': '2099-11-18T04:59:00.000Z',
};

void main() {
  sqfliteFfiInit();
  late List<http.Request> calls;
  late Map<String, Object> answers;

  setUp(() {
    calls = [];
    answers = {};
  });

  Iterable<Uri> reads(String path) =>
      calls.map((r) => r.url).where((u) => u.path.endsWith('/$path'));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
    }
  }

  Future<void> mount(
    WidgetTester tester,
    Widget screen, {
    String role = 'cliente',
  }) async {
    tester.view.physicalSize = const Size(1000, 20000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late LocalDatabase local;
    await tester.runAsync(() async {
      local = LocalDatabase(
        await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(
            version: 2,
            onCreate: LocalDatabase.create,
          ),
        ),
      );
    });
    final app =
        AppState()
          ..loading = false
          ..profile = Profile.fromJson({
            'id': 'client',
            'role': role,
            'name': 'Ana',
            'district': 'Castilla',
            'description': '',
            'categories': [],
          })
          ..local = local
          ..repository = _Market(
            ApiClient(
              baseUrl: 'https://fixture.invalid',
              publicKey: 'fixture',
              token: () async => 'fixture.token.value',
              client: MockClient((request) async {
                calls.add(request);
                final key = request.url.pathSegments.last;
                return http.Response(jsonEncode(answers[key] ?? []), 200);
              }),
            ),
          );
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(home: Scaffold(body: screen)),
      ),
    );
    await settle(tester);
  }

  testWidgets('Mis pedidos pagina de 30 en 30 y filtrar vuelve al inicio', (
    tester,
  ) async {
    answers['orders'] = [for (var i = 0; i < 30; i++) _order(i)];
    await mount(tester, const OrdersScreen());
    expect(reads('orders').last.queryParameters['offset'], '0');
    expect(reads('orders').last.queryParameters['client_id'], 'eq.client');
    expect(find.text('Página 1'), findsOneWidget);

    await tester.tap(find.text('Siguiente'));
    await tester.pump();
    await settle(tester);
    expect(reads('orders').last.queryParameters['offset'], '30');
    expect(find.text('Página 2'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Todos'));
    await tester.pump();
    await settle(tester);
    await tester.tap(find.byType(ChoiceChip).at(1));
    await tester.pump();
    await settle(tester);
    expect(reads('orders').last.queryParameters['status'], 'eq.confirmed');
    expect(reads('orders').last.queryParameters['offset'], '0');
    expect(find.text('Página 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('El detalle del pedido muestra contacto e historial', (
    tester,
  ) async {
    answers['orders'] = [_order(1)];
    answers['order_contact'] = {
      'contact_name': 'Rosa Taller',
      'phone': '999888777',
    };
    answers['order_history'] = [
      {
        'new_status': 'confirmed',
        'created_at': '2026-11-25T10:00:00Z',
        'actor_id': 'client',
      },
    ];
    await mount(tester, const OrderDetailScreen('o1'));
    expect(find.text('Contacto del negocio'), findsOneWidget);
    expect(find.text('Rosa Taller'), findsOneWidget);
    expect(find.text('999888777'), findsOneWidget);
    final contact = calls.singleWhere(
      (r) => r.url.path.endsWith('/rpc/order_contact'),
    );
    expect(jsonDecode(contact.body), {'p_order': 'o1'});
    expect(reads('order_history').single.queryParameters['order_id'], 'eq.o1');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Sin teléfono ni nombre se avisa en el detalle', (tester) async {
    answers['orders'] = [_order(1)];
    answers['order_contact'] = {'contact_name': null, 'phone': ''};
    await mount(tester, const OrderDetailScreen('o1'));
    expect(find.text('La otra parte aún no agregó teléfono.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Las propuestas del negocio se paginan', (tester) async {
    answers['quotes'] = [for (var i = 0; i < 30; i++) _quote(i)];
    await mount(tester, const BusinessQuotesScreen());
    expect(reads('quotes').last.queryParameters['business_id'], 'eq.client');
    await tester.tap(find.text('Siguiente'));
    await tester.pump();
    await settle(tester);
    expect(reads('quotes').last.queryParameters['offset'], '30');
    await tester.tap(find.text('Anterior'));
    await tester.pump();
    await settle(tester);
    expect(find.text('Página 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('El negocio ve si ya cotizó la solicitud', (tester) async {
    answers['requests'] = [
      {
        'id': 'r1',
        'owner_id': 'other',
        'title': '30 polos',
        'detail': 'Polos',
        'category_id': 'estampado',
        'district': 'Castilla',
        'status': 'open',
        'quantity': 30,
        'version': 1,
        'desired_date': '2099-12-01',
      },
    ];
    answers['quotes'] = [_quote(1)];
    await mount(tester, const RequestDetailScreen('r1'), role: 'negocio');
    expect(reads('quotes').single.queryParameters['request_id'], 'eq.r1');
    expect(find.text('Revisar mi cotización'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('La comparación lee las cotizaciones de la solicitud y el negocio', (
    tester,
  ) async {
    answers['quotes'] = [_quote(1)];
    answers['profiles'] = [
      {
        'id': 'biz',
        'role': 'negocio',
        'name': 'Taller Uno',
        'district': 'Castilla',
        'description': '',
        'categories': [],
      },
    ];
    final request = RequestItem.fromJson({
      'id': 'r1',
      'owner_id': 'client',
      'title': '30 polos',
      'detail': 'Polos',
      'category_id': 'estampado',
      'district': 'Castilla',
      'status': 'open',
      'quantity': 30,
      'version': 1,
      'desired_date': '2099-12-01',
    });
    await mount(
      tester,
      SingleChildScrollView(child: QuoteComparison(request: request)),
    );
    expect(reads('quotes').single.queryParameters['request_id'], 'eq.r1');
    expect(reads('profiles').single.queryParameters['id'], 'eq.biz');
    expect(find.text('Taller Uno'), findsOneWidget);
    expect(find.text('Aceptar cotización'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
