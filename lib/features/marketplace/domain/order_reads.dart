import '../../../core/domain/models.dart';

/// Contact data shared only between the two parties of an order.
class OrderContact {
  final String name, phone;
  OrderContact.fromJson(Json j)
    : name = (j['contact_name'] ?? '').toString(),
      phone = (j['phone'] ?? '').toString();
}

/// Read side of the order screens. MarketRepository is the adapter; tests
/// provide a fake.
abstract class OrderReads {
  Future<List<OrderItem>> orders({
    required bool business,
    String? status,
    int offset = 0,
  });
  Future<OrderItem> order(String id);
  Future<OrderContact> orderContact(String order);
  Future<List<Json>> history(String order);
}
