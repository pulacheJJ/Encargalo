import 'package:flutter_test/flutter_test.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/features/marketplace/domain/order_actions.dart';
import 'package:encargalo/features/marketplace/presentation/order_controllers.dart';

OrderItem order({
  String status = 'confirmed',
  String promised = '2099-12-01',
  int version = 3,
}) => OrderItem.fromJson({
  'id': 'o1',
  'request_id': 'r1',
  'client_id': 'client',
  'business_id': 'biz',
  'business_name': 'Taller Uno',
  'title': '30 polos',
  'conditions': 'Entrega en taller',
  'status': status,
  'total_cents': 20000,
  'quantity': 30,
  'version': version,
  'promised_date': promised,
  'deposit_cents': 5000,
  'paid_cents': 0,
  'payments_required': true,
});

Quote quote({String status = 'sent', String expires = '2099-01-01T00:00:00Z'}) =>
    Quote.fromJson({
      'id': 'q1',
      'request_id': 'r1',
      'business_id': 'biz',
      'conditions': 'Entrega en taller',
      'status': status,
      'total_cents': 20000,
      'quantity': 30,
      'version': 1,
      'promised_date': '2099-11-20',
      'expires_at': expires,
      'deposit_cents': 5000,
    });

RequestItem request(String status) => RequestItem.fromJson({
  'id': 'r1',
  'owner_id': 'client',
  'title': '30 polos',
  'detail': 'Polos',
  'category_id': 'estampado',
  'district': 'Castilla',
  'status': status,
  'quantity': 30,
  'version': 1,
  'desired_date': '2099-12-01',
});

class FakeActions implements OrderActions {
  final accepted = <(String, String)>[];
  final transitions = <(String, String, String, int)>[];
  int failures = 0;
  @override
  Future<OrderItem> accept(String quote, String op) async {
    accepted.add((quote, op));
    if (failures > 0) {
      failures--;
      throw StateError('sin conexión');
    }
    return order();
  }

  @override
  Future<void> transition(OrderItem o, String status, String op) async {
    transitions.add((o.id, status, op, o.version));
    if (failures > 0) {
      failures--;
      throw StateError('sin conexión');
    }
  }
}

void main() {
  group('QuoteAcceptor', () {
    test('Solo se ofrece aceptar una cotización enviada de una solicitud abierta', () {
      final fake = FakeActions();
      final acceptor = QuoteAcceptor(fake);
      expect(acceptor.canOffer(quote(), request('open')), isTrue);
      expect(acceptor.canOffer(quote(status: 'accepted'), request('open')), isFalse);
      expect(acceptor.canOffer(quote(), request('awarded')), isFalse);
    });

    test('Una cotización vencida no se puede aceptar', () {
      final acceptor = QuoteAcceptor(FakeActions());
      final now = DateTime.utc(2026, 11, 25, 12);
      expect(acceptor.isExpired(quote(expires: '2026-11-25T11:59:00Z'), now), isTrue);
      expect(acceptor.isExpired(quote(expires: '2026-11-25T12:01:00Z'), now), isFalse);
    });

    test('Aceptar devuelve el pedido y reintentar usa la misma operación', () async {
      final fake = FakeActions()..failures = 1;
      final acceptor = QuoteAcceptor(fake);
      await expectLater(acceptor.accept(quote()), throwsStateError);
      final created = await acceptor.accept(quote());
      expect(created.id, 'o1');
      expect(fake.accepted.length, 2);
      expect(fake.accepted[0], ('q1', acceptor.operation));
      expect(fake.accepted[1], ('q1', acceptor.operation));
    });
  });

  group('OrderTracker', () {
    test('Avanzar envía el estado, la versión y una operación estable ante un fallo', () async {
      final fake = FakeActions()..failures = 1;
      final tracker = OrderTracker(fake);
      final o = order();
      await expectLater(tracker.advance(o, 'production'), throwsStateError);
      await tracker.advance(o, 'production');
      expect(fake.transitions.length, 2);
      expect(fake.transitions[0].$3, fake.transitions[1].$3);
      expect(fake.transitions[0], ('o1', 'production', fake.transitions[0].$3, 3));
    });

    test('Tras un éxito la operación se descarta y el siguiente intento usa otra', () async {
      final fake = FakeActions();
      final tracker = OrderTracker(fake);
      await tracker.advance(order(), 'production');
      await tracker.advance(order(), 'production');
      expect(fake.transitions[0].$3, isNot(fake.transitions[1].$3));
    });

    test('Cada estado destino tiene su propia operación', () async {
      final fake = FakeActions();
      final tracker = OrderTracker(fake);
      await tracker.advance(order(), 'production');
      await tracker.advance(order(status: 'production'), 'ready');
      expect(fake.transitions[0].$3, isNot(fake.transitions[1].$3));
    });
  });

  group('OrderItem.isOverdue', () {
    final now = DateTime(2026, 11, 25, 15);
    test('Vencido solo si la fecha pasó y el pedido sigue abierto', () {
      expect(order(promised: '2026-11-24').isOverdue(now), isTrue);
      expect(order(promised: '2026-11-25').isOverdue(now), isFalse);
      expect(order(promised: '2026-11-24', status: 'delivered').isOverdue(now), isFalse);
      expect(order(promised: '2026-11-24', status: 'cancelled').isOverdue(now), isFalse);
    });
  });
}
