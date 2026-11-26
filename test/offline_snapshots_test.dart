import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/core/network/api_client.dart';
import 'package:encargalo/core/network/offline_snapshots.dart';
import 'package:encargalo/core/storage/local_database.dart';
import 'package:encargalo/core/storage/local_snapshot_store.dart';

class MemoryStore implements SnapshotStore {
  final saved = <String, Snapshot>{};
  bool failSave = false;
  @override
  Future<void> save(String key, List<Json> rows) async {
    if (failSave) throw StateError('disco lleno');
    saved[key] = Snapshot(DateTime.utc(2026, 11, 25, 10), rows);
  }

  @override
  Future<Snapshot?> read(String key) async => saved[key];
}

void main() {
  sqfliteFfiInit();

  group('OfflineSnapshots', () {
    late MemoryStore store;
    DateTime? staleAt;
    var fresh = 0;
    late OfflineSnapshots snapshots;
    final rows = [
      {'id': 'o1', 'status': 'confirmed'},
    ];
    setUp(() {
      store = MemoryStore();
      staleAt = null;
      fresh = 0;
      snapshots = OfflineSnapshots(
        store,
        onStale: (at) => staleAt = at,
        onFresh: () => fresh++,
      );
    });

    test('Una lectura correcta se guarda y se devuelve sin avisar de datos viejos', () async {
      expect(await snapshots.select('orders:1', () async => rows), rows);
      expect(store.saved['orders:1']!.rows, rows);
      expect(fresh, 1);
      expect(staleAt, isNull);
    });

    test('Sin conexión se devuelve la última copia y se informa desde cuándo', () async {
      await snapshots.select('orders:1', () async => rows);
      final served = await snapshots.select(
        'orders:1',
        () async => throw ApiFailure('Sin conexión', retryable: true),
      );
      expect(served, rows);
      expect(staleAt, DateTime.utc(2026, 11, 25, 10));
      expect(fresh, 1);
    });

    test('Sin conexión y sin copia el error original sube', () async {
      await expectLater(
        snapshots.select('orders:1', () async => throw ApiFailure('Sin conexión', retryable: true)),
        throwsA(isA<ApiFailure>()),
      );
      expect(staleAt, isNull);
    });

    test('Un rechazo del servidor no se disfraza con la copia guardada', () async {
      await snapshots.select('orders:1', () async => rows);
      for (final status in [401, 403, 404, 409]) {
        await expectLater(
          snapshots.select('orders:1', () async => throw ApiFailure('No', status: status)),
          throwsA(isA<ApiFailure>()),
        );
      }
      expect(staleAt, isNull);
    });

    test('Un error que no es de red tampoco se oculta', () async {
      await snapshots.select('orders:1', () async => rows);
      await expectLater(
        snapshots.select('orders:1', () async => throw StateError('bug')),
        throwsStateError,
      );
    });

    test('Si no se puede guardar la copia, los datos frescos igual se devuelven', () async {
      store.failSave = true;
      expect(await snapshots.select('orders:1', () async => rows), rows);
      expect(fresh, 1);
    });
  });

  group('LocalSnapshotStore', () {
    late LocalDatabase local;
    setUp(() async {
      local = LocalDatabase(
        await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(version: 2, onCreate: LocalDatabase.create),
        ),
      );
    });
    tearDown(() => local.db.close());

    test('Guarda y recupera filas y la fecha de guardado', () async {
      final before = DateTime.now().toUtc().subtract(const Duration(seconds: 1));
      final store = LocalSnapshotStore(local, 'ana');
      await store.save('orders:1', [
        {'id': 'o1', 'total_cents': 20000},
      ]);
      final snap = (await store.read('orders:1'))!;
      expect(snap.rows, [
        {'id': 'o1', 'total_cents': 20000},
      ]);
      expect(snap.savedAt.isAfter(before), isTrue);
      expect(await store.read('otra'), isNull);
    });

    test('Cada cuenta ve solo sus copias y cerrar sesión borra solo las suyas', () async {
      final ana = LocalSnapshotStore(local, 'ana');
      final beto = LocalSnapshotStore(local, 'beto');
      await ana.save('orders:1', [
        {'id': 'de-ana'},
      ]);
      await beto.save('orders:1', [
        {'id': 'de-beto'},
      ]);
      await local.cache(quoteDraftKey('ana', 'req1'), '{"operation":"x"}', const Duration(days: 1));
      expect((await ana.read('orders:1'))!.rows.single['id'], 'de-ana');
      expect((await beto.read('orders:1'))!.rows.single['id'], 'de-beto');

      await ana.clear();
      expect(await ana.read('orders:1'), isNull);
      expect(await beto.read('orders:1'), isNotNull);
      expect(await local.cached(quoteDraftKey('ana', 'req1')), isNotNull);
    });

    test('Las copias vencen', () async {
      final store = LocalSnapshotStore(local, 'ana', ttl: const Duration(milliseconds: 5));
      await store.save('orders:1', [
        {'id': 'o1'},
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(await store.read('orders:1'), isNull);
    });
  });
}
