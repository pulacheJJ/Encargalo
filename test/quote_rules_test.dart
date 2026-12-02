import 'package:flutter_test/flutter_test.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/features/marketplace/domain/quote_rules.dart';

void main() {
  test('La clave del borrador de cotización es una sola y estable', () {
    expect(quoteDraftKey('owner', 'req-1'), 'quote-draft:owner:req-1');
  });

  test('Total: acepta importes válidos y conserva el mensaje de error', () {
    expect(validateQuoteTotal('100'), isNull);
    expect(validateQuoteTotal('12,5'), isNull);
    expect(validateQuoteTotal('abc'), contains('Ingrese soles'));
    expect(validateQuoteTotal(null), contains('Ingrese soles'));
    expect(validateQuoteTotal('0'), contains('entre S/ 0.01'));
  });

  test('Adelanto: entre 0 y 50 % del total, con los mensajes originales', () {
    expect(validateQuoteDeposit('50', '100'), isNull);
    expect(validateQuoteDeposit('0', '100'), isNull);
    expect(validateQuoteDeposit('50.01', '100'), 'El adelanto máximo es el 50%');
    expect(validateQuoteDeposit('x', '100'), 'Ingresa 0 o un importe válido');
    // Con un total inválido el mensaje es el mismo que con un adelanto inválido.
    expect(validateQuoteDeposit('10', ''), 'Ingresa 0 o un importe válido');
  });

  test('Condiciones: mínimo cinco caracteres sin contar espacios de los bordes', () {
    expect(validateQuoteConditions('abcd'), 'Describa las condiciones');
    expect(validateQuoteConditions('  abcd  '), 'Describa las condiciones');
    expect(validateQuoteConditions(null), 'Describa las condiciones');
    expect(validateQuoteConditions('  abcde '), isNull);
  });

  test('Vigencia: cierra a las 23:59 y por defecto dura dos días', () {
    expect(quoteExpiryAt(DateTime(2026, 11, 25, 8, 3)), DateTime(2026, 11, 25, 23, 59));
    final now = DateTime(2026, 11, 25, 8, 3);
    expect(defaultQuoteExpiry(now), DateTime(2026, 11, 27, 8, 3));
  });

  test('Importes en texto para rellenar el formulario', () {
    expect(centsText(12305), '123.05');
    expect(centsText(5), '0.05');
    expect(centsText(10000), '100.00');
  });

  test('La carga enviada a la cola tiene exactamente las siete claves esperadas', () {
    final payload = quotePayload(
      id: 'q1',
      requestId: 'r1',
      totalCents: 12300,
      depositCents: 5000,
      conditions: '  Entrega en taller  ',
      promised: DateTime(2026, 12, 1),
      expires: DateTime.utc(2026, 11, 27, 23, 59),
    );
    expect(payload, {
      'id': 'q1',
      'request_id': 'r1',
      'total_cents': 12300,
      'deposit_cents': 5000,
      'conditions': 'Entrega en taller',
      'promised_date': '2026-12-01',
      'expires_at': '2026-11-27T23:59:00.000Z',
    });
  });
}
