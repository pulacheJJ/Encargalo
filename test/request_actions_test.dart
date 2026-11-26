import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/core/storage/local_database.dart';
import 'package:encargalo/features/marketplace/domain/request_lookup.dart';
import 'package:encargalo/features/marketplace/presentation/request_actions.dart';

RequestItem request() => RequestItem.fromJson({
  'id': 'req1',
  'owner_id': 'owner',
  'title': '30 polos',
  'detail': 'Polos morados de algodón',
  'category_id': 'estampado',
  'district': 'Salitral',
  'status': 'open',
  'quantity': 30,
  'version': 5,
  'desired_date': '2099-12-01',
  'location_code': '200608',
  'specifications': {'color': 'morado'},
});

Quote quote() => Quote.fromJson({
  'id': 'q1',
  'request_id': 'req1',
  'business_id': 'biz',
  'conditions': 'Entrega en taller',
  'status': 'sent',
  'total_cents': 20000,
  'quantity': 30,
  'version': 1,
  'promised_date': '2099-11-20',
  'expires_at': '2099-11-18T04:59:00.000Z',
  'deposit_cents': 5000,
});

class FakeLookup implements RequestLookup {
  List<Quote> quoteList = [];
  Delivery? deliveryResult;
  int deliveryCalls = 0;
  @override
  Future<List<Quote>> quotes({String? request, int offset = 0}) async => quoteList;
  @override
  Future<Delivery?> delivery(String id) async {
    deliveryCalls++;
    return deliveryResult;
  }
}

void main() {
  sqfliteFfiInit();
  late LocalDatabase local;
  late FakeLookup lookup;
  var synced = 0;
  RequestActions actions() => RequestActions(
    lookup,
    local,
    owner: 'owner',
    synchronize: () async => synced++,
  );

  setUp(() async {
    synced = 0;
    lookup = FakeLookup();
    local = LocalDatabase(
      await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 2, onCreate: LocalDatabase.create),
      ),
    );
  });
  tearDown(() => local.db.close());

  group('prepareEdit', () {
    test('Con cotizaciones no se edita y no se consulta la entrega', () async {
      lookup.quoteList = [quote()];
      final result = await actions().prepareEdit(request());
      expect(result.block, EditBlock.hasQuotes);
      expect(result.draft, isNull);
      expect(lookup.deliveryCalls, 0);
    });

    test('Con una operación pendiente de la misma solicitud no se edita', () async {
      await local.enqueue(
        RequestDraft(id: 'req1', ownerId: 'owner', title: 'Pendiente'),
      );
      final result = await actions().prepareEdit(request());
      expect(result.block, EditBlock.pendingOperation);
      expect(result.draft, isNull);
      expect(lookup.deliveryCalls, 0);
    });

    test('Una operación pendiente de otra solicitud no bloquea', () async {
      await local.enqueue(RequestDraft(id: 'otra', ownerId: 'owner'));
      expect((await actions().prepareEdit(request())).block, isNull);
    });

    test('Sin bloqueos devuelve un borrador con todos los datos de la solicitud', () async {
      lookup.deliveryResult = Delivery(latitude: -5.2, longitude: -80.6, accuracy: 12);
      final result = await actions().prepareEdit(request());
      expect(result.block, isNull);
      final d = result.draft!;
      expect(d.id, 'req1');
      expect(d.ownerId, 'owner');
      expect(d.title, '30 polos');
      expect(d.detail, 'Polos morados de algodón');
      expect(d.categoryId, 'estampado');
      expect(d.district, 'Salitral');
      expect(d.quantity, 30);
      expect(d.desiredDate, DateTime.parse('2099-12-01'));
      expect(d.remoteVersion, 5);
      expect(d.locationCode, '200608');
      expect(d.specifications, {'color': 'morado'});
      expect(d.delivery.latitude, -5.2);
    });
  });

  group('cancel', () {
    Future<Map<String, dynamic>> queued() async {
      final row = (await local.pending('owner')).single;
      return {
        'action': row['action'],
        'entity': row['entity'],
        'payload': jsonDecode(row['payload'] as String),
      };
    }

    test('Con borrador local lo reutiliza, fija la versión remota y sincroniza', () async {
      await local.saveDraft(
        RequestDraft(
          id: 'req1',
          ownerId: 'owner',
          title: 'Editado en local',
          detail: 'Detalle local de la solicitud',
          district: 'Salitral',
          locationCode: '200608',
          remoteVersion: 2,
        ),
      );
      await actions().cancel(request());
      final row = await queued();
      expect(row['action'], 'delete');
      expect(row['entity'], 'req1');
      expect(row['payload']['title'], 'Editado en local');
      expect(row['payload']['location_code'], '200608');
      expect(row['payload']['remote_version'], 5);
      expect(synced, 1);
    });

    test('Sin borrador local construye uno desde la solicitud, sin entrega ni ubicación', () async {
      await actions().cancel(request());
      final row = await queued();
      expect(row['action'], 'delete');
      expect(row['payload']['title'], '30 polos');
      expect(row['payload']['remote_version'], 5);
      expect(row['payload']['location_code'], isNull);
      expect(synced, 1);
    });

    test('Si ya hay una operación pendiente no se encola otra y no se sincroniza', () async {
      await local.enqueue(RequestDraft(id: 'req1', ownerId: 'owner'));
      await expectLater(actions().cancel(request()), throwsStateError);
      expect(synced, 0);
    });
  });
}
