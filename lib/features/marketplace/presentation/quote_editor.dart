import 'package:flutter/foundation.dart';
import '../../../core/domain/json_codec.dart';
import '../../../core/domain/models.dart';
import '../../../core/storage/local_database.dart';
import '../domain/quote_rules.dart';

/// Business logic of the quote form, following the RequestEditor pattern:
/// the screen keeps text controllers, pickers and dialogs; this controller
/// owns the draft, its local persistence and the offline submit flow.
class QuoteEditor extends ChangeNotifier {
  final RequestItem request;
  final Quote? existing;
  final LocalDatabase local;
  final String owner;
  final Future<void> Function() synchronize;
  final DateTime Function() _clock;
  String total = '', conditions = '', deposit = '0';
  late DateTime promised, expires;
  late String id, operation;
  bool restored = false, sending = false;
  bool _disposed = false;

  QuoteEditor(
    this.request,
    this.local, {
    required this.owner,
    required this.synchronize,
    this.existing,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    final q = existing;
    id = q?.id ?? uuid.v4();
    operation = uuid.v4();
    promised = q?.promisedDate ?? request.desiredDate;
    expires = q?.expiresAt ?? defaultQuoteExpiry(_clock());
    if (q != null) {
      total = centsText(q.totalCents);
      conditions = q.conditions;
      deposit = (q.depositCents / 100).toStringAsFixed(2);
    }
  }

  String get cacheKey => quoteDraftKey(owner, request.id);

  bool get canEdit =>
      !sending &&
      request.status == 'open' &&
      (existing == null || existing!.status == 'sent');

  bool desiredDateExpired(DateTime now) =>
      request.desiredDate.isBefore(DateTime(now.year, now.month, now.day));

  /// Loads the unsent draft saved for this request, if any. The saved draft
  /// replaces the values prefilled from an existing quote.
  Future<bool> restore() async {
    final raw = await local.cached(cacheKey);
    if (raw == null || _disposed) return false;
    final j = decodeJson(raw);
    total = j['total'];
    conditions = j['conditions'];
    deposit = j['deposit'] ?? '0';
    promised = DateTime.parse(j['promised']);
    expires = DateTime.parse(j['expires']);
    id = j['id'];
    operation = j['operation'];
    restored = true;
    notifyListeners();
    return true;
  }

  Future<void> save() => local.cache(
    cacheKey,
    encodeJson({
      'total': total,
      'conditions': conditions,
      'deposit': deposit,
      'promised': promised.toIso8601String(),
      'expires': expires.toIso8601String(),
      'id': id,
      'operation': operation,
    }),
    const Duration(days: 30),
  );

  // Any change to the draft is a new idempotency key for the queue.
  Future<void> _changed() async {
    operation = uuid.v4();
    await save();
  }

  Future<void> edit({String? total, String? deposit, String? conditions}) {
    if (total != null) this.total = total;
    if (deposit != null) this.deposit = deposit;
    if (conditions != null) this.conditions = conditions;
    return _changed();
  }

  Future<void> setPromised(DateTime day) {
    promised = day;
    notifyListeners();
    return _changed();
  }

  Future<void> setExpires(DateTime day) {
    expires = quoteExpiryAt(day);
    notifyListeners();
    return _changed();
  }

  /// Queues the quote, tries to sync it and reports whether it is still
  /// waiting for the cloud afterwards.
  Future<bool> submit() async {
    final queued = operation;
    sending = true;
    notifyListeners();
    try {
      await local.enqueueQuote(
        owner,
        quotePayload(
          id: id,
          requestId: request.id,
          totalCents: parseMoney(total),
          depositCents: parseMoney(deposit, allowZero: true),
          conditions: conditions,
          promised: promised,
          expires: expires,
        ),
        queued,
        existing?.version ?? 0,
      );
      await synchronize();
    } finally {
      sending = false;
      if (!_disposed) notifyListeners();
    }
    return (await local.pending(owner)).any((item) => item['id'] == queued);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
