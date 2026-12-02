import 'package:flutter_test/flutter_test.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/features/marketplace/domain/order_reads.dart';
import 'package:encargalo/features/marketplace/presentation/order_controllers.dart';
import 'package:encargalo/features/marketplace/presentation/page_cursor.dart';

class FakeOrderReads implements OrderReads {
  final calls = <String>[];
  @override
  Future<List<OrderItem>> orders({
    required bool business,
    String? status,
    int offset = 0,
  }) async {
    calls.add('orders $business $status $offset');
    return [];
  }

  @override
  Future<OrderItem> order(String id) async {
    calls.add('order $id');
    throw StateError('no disponible');
  }

  @override
  Future<OrderContact> orderContact(String order) async {
    calls.add('contact $order');
    return OrderContact.fromJson({'contact_name': 'Rosa', 'phone': '999'});
  }

  @override
  Future<List<Json>> history(String order) async {
    calls.add('history $order');
    return [];
  }
}

void main() {
  group('PageCursor', () {
    test('Avanza y retrocede de 30 en 30', () {
      final page = PageCursor();
      expect((page.offset, page.number, page.hasPrevious), (0, 1, false));
      expect(page.hasNext(29), isFalse);
      expect(page.hasNext(30), isTrue);
      page.next();
      expect((page.offset, page.number, page.hasPrevious), (30, 2, true));
      page.previous();
      expect(page.offset, 0);
    });
  });

  group('OrderBrowser', () {
    test('Pide los pedidos con el rol, el estado y la página', () async {
      final reads = FakeOrderReads();
      final browser = OrderBrowser(reads)..page.next();
      await browser.load(business: true);
      expect(reads.calls, ['orders true null 30']);
    });

    test('Cambiar el filtro vuelve a la primera página', () async {
      final reads = FakeOrderReads();
      final browser = OrderBrowser(reads)..page.next();
      browser.filter('ready');
      await browser.load(business: false);
      expect(browser.status, 'ready');
      expect(reads.calls, ['orders false ready 0']);
    });
  });

  group('OrderViewer', () {
    test('Lee el pedido, el contacto y el historial del mismo id', () async {
      final reads = FakeOrderReads();
      final viewer = OrderViewer(reads, 'o1');
      await expectLater(viewer.load(), throwsStateError);
      expect((await viewer.contact()).name, 'Rosa');
      await viewer.history();
      expect(reads.calls, ['order o1', 'contact o1', 'history o1']);
    });
  });

  group('OrderContact', () {
    test('Los datos ausentes quedan vacíos', () {
      final contact = OrderContact.fromJson({'contact_name': null});
      expect((contact.name, contact.phone), ('', ''));
    });
  });
}
