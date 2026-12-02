import '../../../core/domain/models.dart';

/// Read side of the quote screens. MarketRepository is the adapter; tests
/// provide a fake.
abstract class QuoteReads {
  Future<List<Quote>> quotes({String? request, int offset = 0});
  Future<Profile> profile([String? id]);
}
