import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/core/network/api_client.dart';
import 'package:encargalo/core/network/offline_snapshots.dart';
import 'package:encargalo/core/storage/local_database.dart';
import 'package:encargalo/core/storage/local_snapshot_store.dart';

class DelayedStore implements SnapshotStore {
  final SnapshotStore delegate;
  final started = Completer<void>();
  final release = Completer<void>();
  DelayedStore(this.delegate);
  @override
  Future<void> save(String key, List<Json> rows) async {
    started.complete();
    await release.future;
    await delegate.save(key, rows);
  }

  @override
  Future<Snapshot?> read(String key) => delegate.read(key);
}

void main() {
  sqfliteFfiInit();
  late LocalDatabase local;
  late LocalSnapshotStore store;
  late OfflineSnapshots snapshots;
  DateTime? notice;
  var calls = 0;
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
    store = LocalSnapshotStore(local);
    notice = null;
    calls = 0;
    snapshots = OfflineSnapshots(
      store,
      onStale: (at) {
        notice = at;
        calls++;
      },
      onFresh: () {
        notice = null;
        calls++;
      },
    );
  });
  tearDown(() => local.db.close());
  Future<List<Json>> offline() async =>
      throw ApiFailure('Sin red', retryable: true);
  final rows = <Json>[
    {'id': 'one', 'status': 'confirmed'},
  ];

  test(
    'Una consulta fresca de historial no oculta el aviso del pedido antiguo',
    () async {
      await snapshots.select('a:orders:one', () async => rows);
      final copy = await snapshots.select('a:orders:one', offline);
      final saved = notice;
      expect(saved, isNotNull);
      await snapshots.select(
        'a:history:one',
        () async => [
          {'new_status': 'production'},
        ],
      );
      expect(copy.single['status'], 'confirmed');
      expect(notice, saved);
      await snapshots.select(
        'a:orders:one',
        () async => [
          {'id': 'one', 'status': 'production'},
        ],
      );
      expect(notice, isNull);
    },
  );

  test(
    'Se mantiene el aviso hasta refrescar todas las consultas obsoletas',
    () async {
      for (final key in ['a:orders', 'a:quotes']) {
        await snapshots.select(key, () async => rows);
        await snapshots.select(key, offline);
      }
      await snapshots.select('a:quotes', () async => rows);
      expect(notice, isNotNull);
      await snapshots.select('a:orders', () async => rows);
      expect(notice, isNull);
    },
  );

  test(
    'Cerrar cuenta descarta respuesta tardía sin volver a guardar ni avisar',
    () async {
      final response = Completer<List<Json>>();
      final pending = snapshots.select('a:orders', () => response.future);
      final rejected = expectLater(
        pending,
        throwsA(isA<ApiFailure>().having((e) => e.status, 'status', 401)),
      );
      await snapshots.closeAccount('a');
      await store.clearAccount('a');
      final before = calls;
      response.complete(rows);
      await rejected;
      expect(await store.read('a:orders'), isNull);
      expect(calls, before);
    },
  );

  test(
    'Cerrar cuenta espera escrituras ya iniciadas antes de borrar SQLite',
    () async {
      final delayed = DelayedStore(store);
      snapshots = OfflineSnapshots(delayed);
      final pending = snapshots.select('a:orders', () async => rows);
      final rejected = expectLater(pending, throwsA(isA<ApiFailure>()));
      await delayed.started.future;
      var finished = false;
      final closing = snapshots.closeAccount('a').then((_) => finished = true);
      await Future<void>.delayed(Duration.zero);
      expect(finished, isFalse);
      delayed.release.complete();
      await closing;
      await store.clearAccount('a');
      await rejected;
      expect(await store.read('a:orders'), isNull);
    },
  );

  test(
    'Volver a ingresar no rehabilita respuestas de la sesión anterior',
    () async {
      final response = Completer<List<Json>>();
      final old = snapshots.select('a:orders', () => response.future);
      final rejected = expectLater(old, throwsA(isA<ApiFailure>()));
      await snapshots.closeAccount('a');
      snapshots.openAccount('a');
      await snapshots.select(
        'a:orders',
        () async => [
          {'id': 'new'},
        ],
      );
      response.complete(rows);
      await rejected;
      expect((await store.read('a:orders'))!.rows.single['id'], 'new');
    },
  );

  test(
    'Una cuenta cerrada no lee copias hasta una nueva sesión explícita',
    () async {
      await snapshots.select('a:orders', () async => rows);
      await snapshots.closeAccount('a');
      await expectLater(
        snapshots.select('a:orders', offline),
        throwsA(isA<ApiFailure>()),
      );
      snapshots.openAccount('a');
      expect(await snapshots.select('a:orders', offline), rows);
    },
  );

  test('Cerrar una cuenta no borra ni bloquea los datos de otra', () async {
    await snapshots.select('a:orders', () async => rows);
    await snapshots.select(
      'b:orders',
      () async => [
        {'id': 'b'},
      ],
    );
    await snapshots.closeAccount('a');
    await store.clearAccount('a');
    expect((await snapshots.select('b:orders', offline)).single['id'], 'b');
    expect(await store.read('a:orders'), isNull);
  });

  test(
    'Un fallo tardío de otra sesión no recupera caché ni cambia su aviso',
    () async {
      await snapshots.select('a:orders', () async => rows);
      final response = Completer<List<Json>>();
      final pending = snapshots.select('a:orders', () => response.future);
      final rejected = expectLater(
        pending,
        throwsA(isA<ApiFailure>().having((e) => e.status, 'status', 401)),
      );
      await snapshots.closeAccount('a');
      final before = calls;
      response.completeError(ApiFailure('Sin red', retryable: true));
      await rejected;
      expect(calls, before);
      expect(notice, isNull);
    },
  );
}
