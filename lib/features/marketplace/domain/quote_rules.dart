import '../../../core/domain/models.dart';

// Pure quote rules shared by the quote editor and its tests. Messages are the
// ones the form has always shown, so users see no change.

String? validateQuoteTotal(String? value) {
  try {
    parseMoney(value ?? '');
    return null;
  } catch (e) {
    return e.toString();
  }
}

String? validateQuoteDeposit(String? value, String total) {
  try {
    final amount = parseMoney(value ?? '', allowZero: true);
    return amount > parseMoney(total) ~/ 2
        ? 'El adelanto máximo es el 50%'
        : null;
  } catch (_) {
    return 'Ingresa 0 o un importe válido';
  }
}

String? validateQuoteConditions(String? value) =>
    (value?.trim().length ?? 0) < 5 ? 'Describa las condiciones' : null;

/// A quote chosen "valid until" a day is valid through the end of that day.
DateTime quoteExpiryAt(DateTime day) =>
    DateTime(day.year, day.month, day.day, 23, 59);

DateTime defaultQuoteExpiry(DateTime now) => now.add(const Duration(days: 2));

String centsText(int cents) =>
    '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

/// Payload stored in the offline queue and sent to the `submit_quote` RPC.
Json quotePayload({
  required String id,
  required String requestId,
  required int totalCents,
  required int depositCents,
  required String conditions,
  required DateTime promised,
  required DateTime expires,
}) => {
  'id': id,
  'request_id': requestId,
  'total_cents': totalCents,
  'deposit_cents': depositCents,
  'conditions': conditions.trim(),
  'promised_date': dateOnly(promised),
  'expires_at': expires.toUtc().toIso8601String(),
};
