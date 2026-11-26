import '../../../core/domain/models.dart';

/// Read side the request actions need from the cloud. MarketRepository is the
/// adapter; tests provide a fake.
abstract class RequestLookup {
  Future<List<Quote>> quotes({String? request, int offset = 0});
  Future<Delivery?> delivery(String id);
}
