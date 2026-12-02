import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:encargalo/core/background/sync_service.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/core/network/api_client.dart';
import 'package:encargalo/core/storage/local_database.dart';
import 'package:encargalo/features/marketplace/data/market_repository.dart';
import 'package:encargalo/features/marketplace/presentation/order_controllers.dart';
import 'package:encargalo/features/marketplace/presentation/quote_editor.dart';
import 'package:encargalo/features/payments/data/commerce_repository.dart';
import 'package:encargalo/features/payments/presentation/order_commerce_controller.dart';

// Stand-ins for the Supabase auth client: only the signed-in user is read.
class FakeAuth implements GoTrueClient {
  @override
  final User? currentUser;
  FakeAuth(String id)
    : currentUser = User(
        id: id,
        appMetadata: const {},
        userMetadata: const {},
        aud: 'authenticated',
        createdAt: '2026-11-25T00:00:00Z',
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeCloud implements SupabaseClient {
  @override
  final GoTrueClient auth;
  FakeCloud(String id) : auth = FakeAuth(id);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Minimal in-memory cloud with the rules the app relies on: ownership,
/// idempotent operations, optimistic versions and the payment gates. The real
/// SQL rules are covered by backend-tests; this proves the app drives them in
/// the right order.
class FakeBackend {
  bool online = true;
  final requests = <String, Json>{};
  final quotes = <String, Json>{};
  final orders = <String, Json>{};
  final answers = <String, Object?>{};

  String jwt(String sub) =>
      'h.${base64Url.encode(utf8.encode('{"sub":"$sub"}')).replaceAll('=', '')}.s';

  String _sub(String header) {
    final payload = header.split('.')[1];
    final json = utf8.decode(base64Url.decode(base64Url.normalize(payload)));
    return (jsonDecode(json) as Json)['sub'];
  }

  http.Response _ok(Object? value) => http.Response(
    jsonEncode(value),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.Response _conflict(String message) =>
      http.Response(jsonEncode({'message': message, 'code': 'PT409'}), 409);

  Future<http.Response> handle(http.Request r) async {
    if (!online) return http.Response('{}', 503);
    final sub = _sub(r.headers['Authorization']!.replaceFirst('Bearer ', ''));
    final path = r.url.path.split('/rest/v1/').last;
    if (r.method == 'GET') return _get(path, r.url.queryParameters);
    final body = jsonDecode(r.body) as Json;
    final name = path.replaceFirst('rpc/', '');
    final key = '$name:${body['p_operation']}';
    if (answers.containsKey(key)) return _ok(answers[key]);
    final result = _rpc(name, sub, body);
    if (result is http.Response) return result;
    answers[key] = result;
    return _ok(result);
  }

  http.Response _get(String table, Map<String, String> q) {
    final rows = switch (table) {
      'requests' => requests.values,
      'quotes' => quotes.values,
      'orders' => orders.values,
      _ => const <Json>[],
    };
    bool matches(Json row) => q.entries.every((e) {
      if (!e.value.startsWith('eq.')) return true;
      return row[e.key]?.toString() == e.value.substring(3);
    });
    return _ok([
      for (final row in rows.where(matches))
        if (table == 'requests') {...row, 'request_photos': []} else row,
    ]);
  }

  Object? _rpc(String name, String sub, Json a) {
    switch (name) {
      case 'publish_request_v2':
        final d = a['p_data'] as Json;
        final previous = requests[d['id']];
        final row = {
          'id': d['id'],
          'owner_id': sub,
          'title': d['title'],
          'detail': d['detail'],
          'category_id': d['category_id'],
          'district': d['district'],
          'status': 'open',
          'quantity': d['quantity'],
          'version': previous == null ? 1 : (previous['version'] as int) + 1,
          'desired_date': d['desired_date'],
          'location_code': d['location_code'],
          'specifications': d['specifications'],
        };
        requests[d['id']] = row;
        return row;
      case 'submit_quote':
        final d = a['p_data'] as Json;
        final request = requests[d['request_id']]!;
        final previous = quotes[d['id']];
        final row = {
          'id': d['id'],
          'request_id': d['request_id'],
          'business_id': sub,
          'conditions': d['conditions'],
          'status': 'sent',
          'total_cents': d['total_cents'],
          'deposit_cents': d['deposit_cents'],
          'quantity': request['quantity'],
          'version': previous == null ? 1 : (previous['version'] as int) + 1,
          'promised_date': d['promised_date'],
          'expires_at': d['expires_at'],
        };
        quotes[d['id']] = row;
        return row;
      case 'accept_quote':
        final quote = quotes[a['p_quote']]!;
        final request = requests[quote['request_id']]!;
        if (request['owner_id'] != sub) return http.Response('{}', 403);
        quote['status'] = 'accepted';
        request['status'] = 'awarded';
        final order = {
          'id': 'order-${orders.length + 1}',
          'request_id': request['id'],
          'client_id': sub,
          'business_id': quote['business_id'],
          'business_name': 'Taller Uno',
          'title': request['title'],
          'conditions': quote['conditions'],
          'status': 'confirmed',
          'total_cents': quote['total_cents'],
          'quantity': quote['quantity'],
          'version': 1,
          'promised_date': quote['promised_date'],
          'deposit_cents': quote['deposit_cents'],
          'paid_cents': 0,
          'payments_required': true,
        };
        orders[order['id'] as String] = order;
        return order;
      case 'simulate_order_payment':
        final order = orders[a['p_order']]!;
        if (order['client_id'] != sub) return http.Response('{}', 403);
        if (order['version'] != a['p_expected_version']) {
          return _conflict('Pedido cerrado o actualizado');
        }
        if (a['p_approved'] == true) {
          order['paid_cents'] = (order['paid_cents'] as int) + (a['p_amount'] as int);
        }
        order['version'] = (order['version'] as int) + 1;
        return {'simulated': true};
      case 'transition_order':
        final order = orders[a['p_order']]!;
        if (order['version'] != a['p_expected_version']) {
          return _conflict('Pedido cerrado o actualizado');
        }
        final next = a['p_status'];
        final paid = order['paid_cents'] as int;
        final allowed = switch ((order['status'], next, sub == order['business_id'])) {
          ('confirmed', 'production', true) => paid >= (order['deposit_cents'] as int),
          ('production', 'ready', true) => true,
          ('ready', 'delivered', false) => paid >= (order['total_cents'] as int),
          _ => false,
        };
        if (!allowed) return _conflict('Transición no permitida');
        order['status'] = next;
        order['version'] = (order['version'] as int) + 1;
        return <String, dynamic>{};
      default:
        return http.Response('{"message":"rpc desconocida"}', 404);
    }
  }
}

void main() {
  sqfliteFfiInit();

  test('Recorrido completo: publicar sin conexión, cotizar, aceptar, pagar y entregar', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final backend = FakeBackend();
    final local = LocalDatabase(
      await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 2, onCreate: LocalDatabase.create),
      ),
    );
    addTearDown(local.db.close);
    MarketRepository repo(String uid) => MarketRepository(
      ApiClient(
        baseUrl: 'https://fixture.invalid',
        publicKey: 'fixture',
        token: () async => backend.jwt(uid),
        client: MockClient(backend.handle),
      ),
      FakeCloud(uid),
    );
    final client = repo('client1'), biz = repo('biz1');
    final clientSync = SyncService(local, client), bizSync = SyncService(local, biz);
    Future<void> signIn(String uid) => prefs.setString('active_user', uid);

    // 1. The client writes a request while offline; it stays queued, then syncs.
    await signIn('client1');
    final draft = RequestDraft(
      id: uuid.v4(),
      ownerId: 'client1',
      title: '30 polos para la UNP',
      detail: 'Polos de algodón morados, tallas variadas',
      categoryId: 'estampado',
      district: 'Piura',
      quantity: 30,
      locationCode: '200101',
    );
    expect(draft.validate(), isNull);
    await local.enqueue(draft);
    backend.online = false;
    expect(await clientSync.run('client1'), isFalse);
    expect(backend.requests, isEmpty);
    final queued = (await local.pending('client1')).single;
    expect(queued['error'], isNotNull);
    backend.online = true;
    await local.retry('client1', queued['id']);
    expect(await clientSync.run('client1'), isTrue);
    expect(backend.requests[draft.id]!['status'], 'open');
    expect((await local.draft(draft.id, 'client1'))!.syncState, 'synced');

    // 2. A business quotes it through the quote form.
    await signIn('biz1');
    final request = await biz.request(draft.id);
    final form = QuoteEditor(
      request,
      local,
      owner: 'biz1',
      synchronize: () async {
        await bizSync.run('biz1');
      },
    );
    await form.edit(total: '200', deposit: '100', conditions: 'Entrega en cinco días');
    expect(await form.submit(), isFalse, reason: 'la nube confirmó el envío');
    expect(backend.quotes.length, 1);

    // 3. The client compares and accepts it.
    await signIn('client1');
    final quote = (await client.quotes(request: draft.id)).single;
    expect(quote.totalCents, 20000);
    final accepted = await QuoteAcceptor(client).accept(quote);
    expect(accepted.status, 'confirmed');
    expect(accepted.depositCents, 10000);
    expect(accepted.advanceBlockReason(true), isNotNull);

    // 4. Production cannot start before the deposit is paid.
    await signIn('biz1');
    final tracker = OrderTracker(biz);
    await expectLater(tracker.advance(accepted, 'production'), throwsA(isA<ApiFailure>()));
    expect(backend.orders[accepted.id]!['status'], 'confirmed');

    // 5. The client pays the simulated deposit.
    await signIn('client1');
    client.invalidate();
    final commerce = CommerceRepository(client.api, local, () => 'client1');
    await OrderCommerceController(await client.order(accepted.id), commerce).pay('100.00', true);
    expect(backend.orders[accepted.id]!['paid_cents'], 10000);

    // 6. The business advances the order with the fresh version.
    await signIn('biz1');
    biz.invalidate();
    await tracker.advance(await biz.order(accepted.id), 'production');
    biz.invalidate();
    await tracker.advance(await biz.order(accepted.id), 'ready');
    expect(backend.orders[accepted.id]!['status'], 'ready');

    // 7. The balance gates the delivery; after paying it the client confirms.
    await signIn('client1');
    client.invalidate();
    var current = await client.order(accepted.id);
    expect(current.advanceBlockReason(false), isNotNull);
    await OrderCommerceController(current, commerce).pay('100.00', true);
    client.invalidate();
    current = await client.order(accepted.id);
    expect(current.advanceBlockReason(false), isNull);
    expect(current.nextStatus(false), 'delivered');
    await OrderTracker(client).advance(current, 'delivered');
    expect(backend.orders[accepted.id]!['status'], 'delivered');
    expect(backend.orders[accepted.id]!['paid_cents'], 20000);
  });
}
