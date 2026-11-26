import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/core/storage/local_database.dart';
import 'package:encargalo/features/marketplace/presentation/quote_editor.dart';

RequestItem request({String status = 'open', String desired = '2099-12-01'}) =>
    RequestItem.fromJson({
      'id': 'req1',
      'owner_id': 'client',
      'title': '30 polos',
      'detail': 'Polos morados',
      'category_id': 'estampado',
      'district': 'Castilla',
      'status': status,
      'quantity': 30,
      'version': 1,
      'desired_date': desired,
    });

Quote quote({String status = 'sent'}) => Quote.fromJson({
  'id': 'q1',
  'request_id': 'req1',
  'business_id': 'biz',
  'conditions': 'Entrega en taller',
  'status': status,
  'total_cents': 12345,
  'quantity': 30,
  'version': 2,
  'promised_date': '2099-11-20',
  'expires_at': '2099-11-18T04:59:00.000Z',
  'deposit_cents': 5000,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late LocalDatabase local;
  final clock = DateTime(2026, 11, 25, 8, 30);
  var synced = 0;
  Future<void> Function() sync = () async {};

  QuoteEditor editor({Quote? existing, RequestItem? req}) => QuoteEditor(
    req ?? request(),
    local,
    owner: 'owner',
    existing: existing,
    synchronize: () async {
      synced++;
      await sync();
    },
    clock: () => clock,
  );

  setUp(() async {
    synced = 0;
    sync = () async {};
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 2, onCreate: LocalDatabase.create),
    );
    local = LocalDatabase(db);
  });
  tearDown(() => local.db.close());

  test('Estado inicial: fecha deseada, vigencia de dos días y adelanto cero', () {
    final vm = editor();
    expect(vm.total, '');
    expect(vm.deposit, '0');
    expect(vm.promised, DateTime(2099, 12, 1));
    expect(vm.expires, DateTime(2026, 11, 27, 8, 30));
    expect(vm.id, isNotEmpty);
    expect(vm.operation, isNotEmpty);
    expect(vm.canEdit, isTrue);
    expect(vm.restored, isFalse);
  });

  test('Cotización existente rellena el formulario y solo se edita si sigue enviada', () {
    final vm = editor(existing: quote());
    expect(vm.id, 'q1');
    expect(vm.total, '123.45');
    expect(vm.deposit, '50.00');
    expect(vm.conditions, 'Entrega en taller');
    expect(vm.promised, DateTime.parse('2099-11-20'));
    expect(vm.canEdit, isTrue);
    expect(editor(existing: quote(status: 'accepted')).canEdit, isFalse);
    expect(editor(req: request(status: 'awarded')).canEdit, isFalse);
  });

  test('Cada cambio rota la operación y guarda el borrador; otra sesión lo recupera', () async {
    final vm = editor();
    final first = vm.operation;
    await vm.edit(total: '200', conditions: 'Cinco días hábiles');
    expect(vm.operation, isNot(first));
    final stored = jsonDecode((await local.cached(quoteDraftKey('owner', 'req1')))!);
    expect(stored['total'], '200');
    expect(stored['conditions'], 'Cinco días hábiles');
    expect(stored['operation'], vm.operation);

    final again = editor();
    expect(await again.restore(), isTrue);
    expect(again.restored, isTrue);
    expect(again.total, '200');
    expect(again.conditions, 'Cinco días hábiles');
    expect(again.id, vm.id);
    expect(again.operation, vm.operation);
  });

  test('Sin borrador guardado no hay nada que recuperar', () async {
    final vm = editor();
    expect(await vm.restore(), isFalse);
    expect(vm.restored, isFalse);
  });

  test('Fechas: la vigencia cierra a las 23:59 y todo cambio se guarda y avisa', () async {
    final vm = editor();
    var notified = 0;
    vm.addListener(() => notified++);
    final before = vm.operation;
    await vm.setExpires(DateTime(2026, 12, 3, 9));
    expect(vm.expires, DateTime(2026, 12, 3, 23, 59));
    await vm.setPromised(DateTime(2026, 12, 10));
    expect(vm.promised, DateTime(2026, 12, 10));
    expect(vm.operation, isNot(before));
    expect(notified, 2);
    final stored = jsonDecode((await local.cached(quoteDraftKey('owner', 'req1')))!);
    expect(stored['promised'], DateTime(2026, 12, 10).toIso8601String());
  });

  test('La fecha deseada vencida se detecta por día', () {
    final vm = editor(req: request(desired: '2026-11-24'));
    expect(vm.desiredDateExpired(clock), isTrue);
    expect(editor(req: request(desired: '2026-11-25')).desiredDateExpired(clock), isFalse);
  });

  test('Enviar encola la carga exacta, sincroniza y informa si quedó pendiente', () async {
    final vm = editor(existing: quote());
    await vm.edit(total: '200', deposit: '100', conditions: '  Cinco días hábiles ');
    await vm.save();
    final states = <bool>[];
    vm.addListener(() => states.add(vm.sending));
    final queued = vm.operation;

    expect(await vm.submit(), isTrue);
    expect(synced, 1);
    expect(states, [true, false]);
    expect(vm.sending, isFalse);
    final item = (await local.pending('owner')).single;
    expect(item['id'], queued);
    final queuedPayload = jsonDecode(item['payload'] as String);
    expect(queuedPayload['expected_version'], 2);
    expect(queuedPayload['data'], {
      'id': 'q1',
      'request_id': 'req1',
      'total_cents': 20000,
      'deposit_cents': 10000,
      'conditions': 'Cinco días hábiles',
      'promised_date': dateOnly(vm.promised),
      'expires_at': vm.expires.toUtc().toIso8601String(),
    });
  });

  test('Si la nube confirma durante la sincronización ya no queda pendiente y se limpia el borrador', () async {
    final vm = editor();
    await vm.edit(total: '200', conditions: 'Cinco días hábiles');
    await vm.save();
    sync = () async {
      final claimed = await local.claim('owner');
      await local.confirmed(claimed!, 1);
    };
    expect(await vm.submit(), isFalse);
    expect(await local.pending('owner'), isEmpty);
    expect(await local.cached(quoteDraftKey('owner', 'req1')), isNull);
  });

  test('Si falla la sincronización el error sube, el envío queda en cola y se libera el botón', () async {
    final vm = editor();
    await vm.edit(total: '200', conditions: 'Cinco días hábiles');
    sync = () async => throw StateError('sin conexión');
    await expectLater(vm.submit(), throwsStateError);
    expect(vm.sending, isFalse);
    expect((await local.pending('owner')).length, 1);
    expect(await local.cached(quoteDraftKey('owner', 'req1')), isNotNull);
  });
}
