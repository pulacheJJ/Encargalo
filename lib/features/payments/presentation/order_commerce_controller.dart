import 'dart:math' as math;
import '../../../core/domain/models.dart';
import '../domain/commerce.dart';

/// Simulated payment and cancellation rules for one order, separated from the
/// bottom sheets that collect the input. It is built from the order currently
/// on screen, so an order refreshed after a version bump uses its new version.
class OrderCommerceController {
  final OrderItem order;
  final CommerceGateway gateway;
  const OrderCommerceController(this.order, this.gateway);

  int get initialPaymentCents =>
      order.paidCents < order.depositCents
          ? order.depositCents - order.paidCents
          : order.balanceCents;

  /// Retention can never exceed the part of the deposit already paid.
  int get maxRetainedCents => math.min(order.paidCents, order.depositCents);

  /// Before production the cancellation is applied at once, with a full refund.
  bool get cancelsImmediately => order.status == 'confirmed';

  bool get canCancel => !['delivered', 'cancelled'].contains(order.status);

  bool canPay({required bool isBusiness}) =>
      !isBusiness && order.balanceCents > 0;

  String? validatePayment(String? value) {
    try {
      final cents = parseMoney(value ?? '');
      return cents > order.balanceCents
          ? 'El importe supera el saldo pendiente'
          : null;
    } catch (_) {
      return 'Ingresa un importe válido';
    }
  }

  String? validateCancelReason(String? value) =>
      (value?.trim().length ?? 0) < 10
          ? 'Explica el motivo con al menos 10 caracteres'
          : null;

  String? validateRetention(String? value) {
    try {
      final cents = parseMoney(value ?? '', allowZero: true);
      return cents > maxRetainedCents ? 'Supera la retención permitida' : null;
    } catch (_) {
      return 'Ingresa 0 o un importe válido';
    }
  }

  Future<CommerceLedger> ledger() => gateway.ledger(order.id);

  Future<void> pay(String amount, bool approved) =>
      gateway.pay(order.id, parseMoney(amount), approved, order.version);

  Future<void> cancel(String reason, String retained) => gateway.cancel(
    order.id,
    reason,
    cancelsImmediately ? 0 : parseMoney(retained, allowZero: true),
    order.version,
  );

  Future<void> resolve(String cancellation, String decision) =>
      gateway.resolve(cancellation, decision);
}
