import '../../../core/domain/models.dart';

/// Port the order controllers depend on. MarketRepository is the adapter that
/// talks to the cloud; tests provide a fake.
abstract class OrderActions {
  Future<OrderItem> accept(String quote, String op);
  Future<void> transition(OrderItem o, String status, String op);
}
