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
  const OfflineSnapshots(this.store, {this.onStale, this.onFresh});

  Future<List<Json>> select(
    String key,
    Future<List<Json>> Function() load,
  ) async {
    try {
      final rows = await load();
      try {
        await store.save(key, rows);
      } catch (_) {
        // The copy is best effort: a failed write must not hide fresh data.
      }
      onFresh?.call();
      return rows;
    } on ApiFailure catch (e) {
      if (!e.retryable) rethrow;
      final snapshot = await store.read(key);
      if (snapshot == null) rethrow;
      onStale?.call(snapshot.savedAt);
      return snapshot.rows;
    }
  }
}
