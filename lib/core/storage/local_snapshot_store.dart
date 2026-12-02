import 'dart:convert';
import '../domain/models.dart';
import '../network/offline_snapshots.dart';
import 'local_database.dart';

/// Snapshots stored in the local `cache` table. Keys must start with the
/// account id (`<account>:<query>`), so the account is fixed when the read
/// starts: an answer that arrives after an account switch is still saved under
/// the account that asked for it, and a device shared by two accounts never
/// mixes their data.
class LocalSnapshotStore implements SnapshotStore {
  final LocalDatabase local;
  final Duration ttl;
  const LocalSnapshotStore(this.local, {this.ttl = const Duration(days: 7)});

  static const _prefix = 'snapshot:';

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

  /// Removes one account's copies (on sign-out) and nothing else in the cache.
  Future<void> clearAccount(String account) =>
      local.deleteCached('$_prefix$account:');
}
