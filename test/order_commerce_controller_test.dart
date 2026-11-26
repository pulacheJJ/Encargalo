import 'package:flutter_test/flutter_test.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/features/payments/domain/commerce.dart';
import 'package:encargalo/features/payments/presentation/order_commerce_controller.dart';

OrderItem order({
  String status = 'production',
  int paid = 0,
  int deposit = 5000,
  int total = 20000,
  int version = 4,
}) => OrderItem.fromJson({
  'id': 'o1',
  'request_id': 'r1',
  'client_id': 'client',
  'business_id': 'biz',
  'business_name': 'Taller Uno',
  'title': '30 polos',
  'conditions': 'Entrega en taller',
  'status': status,
  'total_cents': total,
  'quantity': 30,
  'version': version,
  'promised_date': '2099-12-01',
  'deposit_cents': deposit,
  'paid_cents': paid,
  'payments_required': true,
});

class FakeGateway implements CommerceGateway {
  final calls = <List<Object?>>[];
  @override
  Future<CommerceLedger> ledger(String order) async {
    calls.add(['ledger', order]);
    return const CommerceLedger([], []);
  }

  @override
  Future<void> pay(String order, int amount, bool approved, int version) async =>
      calls.add(['pay', order, amount, approved, version]);

  @override
  Future<void> cancel(String order, String reason, int retained, int version) async =>
      calls.add(['cancel', order, reason, retained, version]);

  @override
  Future<void> resolve(String cancellation, String decision) async =>
      calls.add(['resolve', cancellation, decision]);
}

void main() {
  late FakeGateway gateway;
  OrderCommerceController controller(OrderItem o) =>
      OrderCommerceController(o, gateway);
  setUp(() => gateway = FakeGateway());

  test('El importe sugerido completa primero el adelanto y luego el saldo', () {
    expect(controller(order()).initialPaymentCents, 5000);
    expect(controller(order(paid: 2000)).initialPaymentCents, 3000);
    expect(controller(order(paid: 5000)).initialPaymentCents, 15000);
  });

  test('Pago: importe válido, mayor que cero y sin superar el saldo', () {
    final c = controller(order(paid: 5000));
    expect(c.validatePayment('150'), isNull);
    expect(c.validatePayment('150.01'), 'El importe supera el saldo pendiente');
    expect(c.validatePayment('abc'), 'Ingresa un importe válido');
    expect(c.validatePayment('0'), 'Ingresa un importe válido');
    expect(c.validatePayment(null), 'Ingresa un importe válido');
  });

  test('Cancelación: motivo de al menos 10 caracteres y retención hasta lo pagado del adelanto', () {
    final c = controller(order(paid: 3000));
    expect(c.maxRetainedCents, 3000);
    expect(controller(order(paid: 9000)).maxRetainedCents, 5000);
    expect(c.validateCancelReason('corto'), 'Explica el motivo con al menos 10 caracteres');
    expect(c.validateCancelReason('  nueve car  '), 'Explica el motivo con al menos 10 caracteres');
    expect(c.validateCancelReason('Motivo suficiente'), isNull);
    expect(c.validateRetention('30'), isNull);
    expect(c.validateRetention('0'), isNull);
    expect(c.validateRetention('30.01'), 'Supera la retención permitida');
    expect(c.validateRetention('x'), 'Ingresa 0 o un importe válido');
  });

  test('Qué acciones se ofrecen según el rol y el estado del pedido', () {
    expect(controller(order()).canPay(isBusiness: false), isTrue);
    expect(controller(order()).canPay(isBusiness: true), isFalse);
    expect(controller(order(paid: 20000)).canPay(isBusiness: false), isFalse);
    expect(controller(order(status: 'cancelled')).canPay(isBusiness: false), isFalse);
    expect(controller(order()).canCancel, isTrue);
    expect(controller(order(status: 'delivered')).canCancel, isFalse);
    expect(controller(order(status: 'cancelled')).canCancel, isFalse);
    expect(controller(order(status: 'confirmed')).cancelsImmediately, isTrue);
    expect(controller(order(status: 'production')).cancelsImmediately, isFalse);
  });

  test('Pagar envía el importe en centavos, el resultado elegido y la versión', () async {
    await controller(order(version: 7)).pay('50.5', false);
    expect(gateway.calls.single, ['pay', 'o1', 5050, false, 7]);
  });

  test('Cancelar antes de producir fuerza retención cero; después envía la propuesta', () async {
    await controller(order(status: 'confirmed', paid: 3000)).cancel('Motivo suficiente', '25');
    await controller(order(status: 'production', paid: 3000, version: 9)).cancel('Motivo suficiente', '25');
    expect(gateway.calls[0], ['cancel', 'o1', 'Motivo suficiente', 0, 4]);
    expect(gateway.calls[1], ['cancel', 'o1', 'Motivo suficiente', 2500, 9]);
  });

  test('Resolver y consultar el libro pasan por la pasarela', () async {
    final c = controller(order());
    await c.resolve('c1', 'accepted');
    await c.ledger();
    expect(gateway.calls, [
      ['resolve', 'c1', 'accepted'],
      ['ledger', 'o1'],
    ]);
  });
}
