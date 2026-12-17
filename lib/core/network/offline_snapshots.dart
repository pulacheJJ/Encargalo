import '../domain/models.dart';
import 'api_client.dart';

class Snapshot {
  final DateTime savedAt;
  final List<Json> rows;
  const Snapshot(this.savedAt, this.rows);
}

/// Where the last successful read of each query is kept.
abstract interface class SnapshotStore {
  Future<void> save(String key, List<Json> rows);
  Future<Snapshot?> read(String key);
}

/// Read-through copy of cloud reads. A successful read refreshes the copy; when
/// the cloud is unreachable (a retryable failure) the last copy is served and
/// [onStale] says since when. Rejections (401, 403, 404, 409...) and other
/// errors are never replaced by old data.
class OfflineSnapshots {
  final SnapshotStore store;
  final void Function(DateTime savedAt)? onStale;
  final void Function()? onFresh;
  final _stale = <String, DateTime>{};
  final _epochs = <String, int>{};
  final _closed = <String>{};
  final _writes = <String, Set<Future<void>>>{};
  OfflineSnapshots(this.store, {this.onStale, this.onFresh});

  String _account(String key) => key.split(':').first;

  void openAccount(String account) {
    _closed.remove(account);
  }

  /// Invalidate reads first, then drain writes already started. The caller can
  /// safely delete the account's disk copies after this completes: no older
  /// response can recreate them or change the next session's offline notice.
  Future<void> closeAccount(String account) async {
    _closed.add(account);
    _epochs[account] = (_epochs[account] ?? 0) + 1;
    _stale.removeWhere((key, _) => _account(key) == account);
    final writes = _writes[account]?.toList() ?? <Future<void>>[];
    await Future.wait(writes);
    _report();
  }

  void _report() {
    if (_stale.isEmpty) {
      onFresh?.call();
    } else {
      onStale?.call(_stale.values.reduce((a, b) => a.isBefore(b) ? a : b));
    }
  }

  Future<List<Json>> select(
    String key,
    Future<List<Json>> Function() load,
  ) async {
    final account = _account(key);
    final epoch = _epochs[account] ?? 0;
    void assertSession() {
      if (_closed.contains(account) || (_epochs[account] ?? 0) != epoch) {
        throw ApiFailure(
          'La sesión cambió. Vuelve a abrir la consulta.',
          status: 401,
        );
      }
    }

    assertSession();
    try {
      final rows = await load();
      assertSession();
      final write = Future<void>.sync(() => store.save(key, rows)).catchError((
        Object _,
      ) {
        // The copy is best effort: a failed write must not hide fresh data.
      });
      final writes = _writes.putIfAbsent(account, () => <Future<void>>{});
      writes.add(write);
      await write;
      writes.remove(write);
      if (writes.isEmpty) _writes.remove(account);
      assertSession();
      _stale.remove(key);
      _report();
      return rows;
    } on ApiFailure catch (e) {
      if (!e.retryable) rethrow;
      assertSession();
      final snapshot = await store.read(key);
      assertSession();
      if (snapshot == null) rethrow;
      _stale[key] = snapshot.savedAt;
      _report();
      return snapshot.rows;
    }
  }
}
