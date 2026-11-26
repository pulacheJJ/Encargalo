import 'dart:convert';
import '../domain/models.dart';
import '../network/offline_snapshots.dart';
import 'local_database.dart';

/// Snapshots stored in the local `cache` table, one namespace per account so a
/// device shared by two accounts never mixes their data.
class LocalSnapshotStore implements SnapshotStore {
  final LocalDatabase local;
  final String owner;
  final Duration ttl;
  const LocalSnapshotStore(
    this.local,
    this.owner, {
    this.ttl = const Duration(days: 7),
  });

  String get _prefix => 'snapshot:$owner:';

  @override
  Future<void> save(String key, List<Json> rows) => local.cache(
    '$_prefix$key',
    jsonEncode({
      'saved': DateTime.now().toUtc().toIso8601String(),
      'rows': rows,
    }),
    ttl,
  );

  @override
  Future<Snapshot?> read(String key) async {
    final raw = await local.cached('$_prefix$key');
    if (raw == null) return null;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    return Snapshot(
      DateTime.parse(j['saved']),
      (j['rows'] as List).map((r) => Map<String, dynamic>.from(r)).toList(),
    );
  }

  /// Removes this account's copies (on sign-out) and nothing else in the cache.
  Future<void> clear() => local.deleteCached(_prefix);
}
