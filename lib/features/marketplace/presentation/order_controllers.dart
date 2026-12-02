import '../../../core/domain/models.dart';
import '../domain/order_actions.dart';
import '../domain/order_reads.dart';
import 'page_cursor.dart';

/// Accept-quote rules for the client's comparison screen. The operation id is
/// created once per screen, so retrying after a failure cannot create two
/// orders.
class QuoteAcceptor {
  final OrderActions actions;
  final String operation = uuid.v4();
  QuoteAcceptor(this.actions);

  bool canOffer(Quote q, RequestItem request) =>
      q.status == 'sent' && request.status == 'open';

  bool isExpired(Quote q, DateTime now) => q.expiresAt.isBefore(now);

  Future<OrderItem> accept(Quote q) => actions.accept(q.id, operation);
}

/// Status filter and paging of the order list.
class OrderBrowser {
  final OrderReads reads;
  final page = PageCursor();
  String? status;
  OrderBrowser(this.reads);

  /// A new filter always starts from the first page.
  void filter(String? next) {
    status = next;
    page.reset();
  }

  Future<List<OrderItem>> load({required bool business}) =>
      reads.orders(business: business, status: status, offset: page.offset);
}

/// Everything the detail screen reads about one order.
class OrderViewer {
  final OrderReads reads;
  final String orderId;
  OrderViewer(this.reads, this.orderId);

  Future<OrderItem> load() => reads.order(orderId);
  Future<OrderContact> contact() => reads.orderContact(orderId);
  Future<List<Json>> history() => reads.history(orderId);
}

/// Advances an order one state at a time. The idempotency key of an attempt is
/// kept after a failure so the retry is the same operation, and discarded after
/// a success so the next transition is a new one.
class OrderTracker {
  final OrderActions actions;
  final _operations = <String, String>{};
  OrderTracker(this.actions);

  Future<void> advance(OrderItem o, String next) async {
    await actions.transition(o, next, _operations.putIfAbsent(next, uuid.v4));
    _operations.remove(next);
  }
}
