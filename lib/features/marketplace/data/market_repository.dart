import 'dart:io';
import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/domain/models.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/offline_snapshots.dart';
import '../../../core/network/query_cache.dart';
import '../../../core/network/signed_urls.dart';
import 'photo_storage.dart';
import '../../home/domain/home_overview.dart';
import '../domain/order_actions.dart';
import '../domain/order_reads.dart';
import '../domain/quote_reads.dart';
import '../domain/request_lookup.dart';

class MarketRepository
    implements OrderActions, OrderReads, QuoteReads, RequestLookup {
  final ApiClient api;
  final SupabaseClient cloud;

  /// Last successful reads of these tables are kept so they can be consulted
  /// without a connection. Requests and the home overview are not covered.
  final OfflineSnapshots? snapshots;
  final PhotoStorage storage;
  MarketRepository(
    this.api,
    this.cloud, {
    this.snapshots,
    PhotoStorage? storage,
  }) : storage = storage ?? SupabasePhotoStorage(cloud);
  static const _offlineTables = {'orders', 'quotes', 'profiles'};
  final _queries = QueryCache();
  void invalidate() => _queries.invalidate();
  void openSnapshotSession(String account) => snapshots?.openAccount(account);
  Future<void> closeSnapshotSession(String account) async {
    invalidate();
    await snapshots?.closeAccount(account);
  }

  Future<List<Json>> _select(String table, {Json? query}) {
    // The account id is read now, so the copy belongs to the account that
    // asked even if another one signs in before the answer arrives.
    final key = '$userId:$table:${jsonEncode(query)}';
    final saved = snapshots;
    return _queries.get(
      key,
      () =>
          saved != null && _offlineTables.contains(table)
              ? saved.select(key, () => api.select(table, query: query))
              : api.select(table, query: query),
    );
  }

  Future<HomeOverview> overview() => _queries.get(
    '$userId:home',
    () async => HomeOverview.fromJson(await api.rpcRecord('home_overview', {})),
  );
  Future<void> _assertAccount(String owner) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (cloud.auth.currentUser?.id != owner ||
        prefs.getString('active_user') != owner) {
      throw ApiFailure(
        'La cuenta cambió o cerró sesión. Se detuvo el envío anterior.',
        status: 401,
      );
    }
  }

  String get userId => cloud.auth.currentUser!.id;
  @override
  Future<Profile> profile([String? id]) async => Profile.fromJson(
    (await _select(
      'profiles',
      query: {'id': 'eq.${id ?? userId}', 'limit': 1},
    )).single,
  );
  Future<List<Category>> categories() => _queries.get(
    'categories',
    () async =>
        (await api.select(
          'categories',
          query: {'order': 'name.asc'},
        )).map(Category.fromJson).toList(),
    ttl: const Duration(hours: 1),
  );
  Future<List<RequestItem>> requests({
    required bool business,
    String search = '',
    String? category,
    String? status,
    String? district,
    int offset = 0,
  }) async {
    final rows = await _select(
      'requests',
      query: {
        'select': '*,request_photos(*)',
        'order': 'created_at.desc,id.desc',
        'limit': 30,
        'offset': offset,
        if (!business) 'owner_id': 'eq.$userId',
        if (business) 'status': 'eq.open',
        if (!business && status != null) 'status': 'eq.$status',
        if (category != null) 'category_id': 'eq.$category',
        if (district != null && district.isNotEmpty) 'district': 'eq.$district',
        if (search.isNotEmpty)
          'title': 'ilike.*${search.replaceAll(RegExp(r'[%*_,()]'), '')}*',
      },
    );
    return rows.map(RequestItem.fromJson).toList();
  }

  Future<RequestItem> request(String id) async {
    final rows = await _select(
      'requests',
      query: {'id': 'eq.$id', 'select': '*,request_photos(*)', 'limit': 1},
    );
    if (rows.isEmpty) {
      throw ApiFailure(
        'La solicitud no está disponible o no tiene permiso.',
        status: 404,
      );
    }
    return RequestItem.fromJson(rows.single);
  }

  @override
  Future<Delivery?> delivery(String id) async {
    final rows = await _select(
      'request_delivery',
      query: {'request_id': 'eq.$id', 'limit': 1},
    );
    return rows.isEmpty ? null : Delivery.fromJson(rows.single);
  }

  @override
  Future<List<Quote>> quotes({String? request, int offset = 0}) async =>
      (await _select(
        'quotes',
        query: {
          if (request != null) 'request_id': 'eq.$request',
          if (request == null) 'business_id': 'eq.$userId',
          'order': 'created_at.desc,id.desc',
          'limit': 30,
          'offset': offset,
        },
      )).map(Quote.fromJson).toList();
  @override
  Future<List<OrderItem>> orders({
    required bool business,
    String? status,
    int offset = 0,
  }) async =>
      (await _select(
        'orders',
        query: {
          business ? 'business_id' : 'client_id': 'eq.$userId',
          if (status != null) 'status': 'eq.$status',
          'order': 'promised_date.asc,id.asc',
          'limit': 30,
          'offset': offset,
        },
      )).map(OrderItem.fromJson).toList();
  @override
  Future<OrderItem> order(String id) async {
    final rows = await _select('orders', query: {'id': 'eq.$id', 'limit': 1});
    if (rows.isEmpty) {
      throw ApiFailure(
        'Pedido no disponible o acceso no autorizado.',
        status: 404,
      );
    }
    return OrderItem.fromJson(rows.single);
  }

  @override
  Future<OrderContact> orderContact(String order) async =>
      OrderContact.fromJson(
        await api.rpcRecord('order_contact', {'p_order': order}),
      );

  @override
  Future<List<Json>> history(String order) {
    Future<List<Json>> load() => api.select(
      'order_history',
      query: {'order_id': 'eq.$order', 'order': 'created_at.asc', 'limit': 10},
    );
    return snapshots?.select('$userId:order_history:$order', load) ?? load();
  }

  Future<List<Notice>> notifications({int offset = 0}) async =>
      (await api.select(
        'notifications',
        query: {
          'recipient_id': 'eq.$userId',
          'order': 'created_at.desc,id.desc',
          'limit': 30,
          'offset': offset,
        },
      )).map(Notice.fromJson).toList();
  static const _photoLinkSeconds = 300;
  late final _photoLinks = SignedUrlCache(
    (path) => cloud.storage
        .from('references')
        .createSignedUrl(path, _photoLinkSeconds),
    lifetime: const Duration(seconds: _photoLinkSeconds),
  );

  /// Private link to a stored photo. [refresh] asks for a new one, used when
  /// the previous link expired before the image finished loading.
  Future<String> imageUrl(Photo p, {bool refresh = false}) =>
      _photoLinks.url(p.objectPath!, refresh: refresh);

  /// Forgets every signed link (on sign-out); they are valid for one account.
  void forgetPhotoLinks() => _photoLinks.clear();
  Future<void> upload(Photo photo, String owner, String request) async {
    await _assertAccount(owner);
    final path = '$owner/$request/${photo.id}.jpg';
    if (photo.objectPath != null) return;
    if (photo.localPath == null || !await File(photo.localPath!).exists()) {
      throw ApiFailure(
        'Falta una foto del borrador. Recupérela o reemplácela.',
      );
    }
    try {
      await storage.upload(path, File(photo.localPath!));
    } on StorageException catch (e) {
      // Una subida confirmada cuya respuesta se perdió se recupera sin sobreescribirla.
      if (e.statusCode != '409' &&
          e.statusCode != '400' &&
          e.error != 'Duplicate') {
        rethrow;
      }
      if (await storage.size(path) != photo.bytes) {
        throw ApiFailure(
          'La foto remota no coincide. Se conservará la copia local.',
        );
      }
    }
    photo.objectPath = path;
  }

  Future<int> publish(RequestDraft d, String op) async {
    await _assertAccount(d.ownerId);
    final error = d.validate();
    if (error != null) throw ApiFailure(error);
    for (final p in d.photos) {
      await upload(p, d.ownerId, d.id);
    }
    await _assertAccount(d.ownerId);
    final r = await api.rpcRecord(
      d.locationCode == null ? 'publish_request' : 'publish_request_v2',
      {
        'p_data': d.toRemote(),
        'p_operation': op,
        'p_expected_version': d.remoteVersion,
      },
      expectedSubject: d.ownerId,
    );
    return r['version'] as int;
  }

  Future<void> deleteRequest(RequestDraft d, String op) async {
    await _assertAccount(d.ownerId);
    await api.rpc('delete_request', {
      'p_id': d.id,
      'p_operation': op,
      'p_expected_version': d.remoteVersion,
    }, expectedSubject: d.ownerId);
  }

  @override
  Future<OrderItem> accept(String quote, String op) async => OrderItem.fromJson(
    await api.rpcRecord('accept_quote', {'p_quote': quote, 'p_operation': op}),
  );
  @override
  Future<void> transition(OrderItem o, String status, String op) =>
      api.rpc('transition_order', {
        'p_order': o.id,
        'p_status': status,
        'p_operation': op,
        'p_expected_version': o.version,
      });
  Future<Quote> submitQuote(
    Json data,
    String op,
    int version, {
    String? owner,
  }) async {
    final actor = owner ?? userId;
    await _assertAccount(actor);
    return Quote.fromJson(
      await api.rpcRecord('submit_quote', {
        'p_data': data,
        'p_operation': op,
        'p_expected_version': version,
      }, expectedSubject: actor),
    );
  }
}
