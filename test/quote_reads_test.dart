import 'package:flutter_test/flutter_test.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/features/marketplace/domain/quote_reads.dart';
import 'package:encargalo/features/marketplace/presentation/quote_browser.dart';

class FakeQuoteReads implements QuoteReads {
  final calls = <String>[];
  @override
  Future<List<Quote>> quotes({String? request, int offset = 0}) async {
    calls.add('quotes $request $offset');
    return [];
  }

  @override
  Future<Profile> profile([String? id]) async {
    calls.add('profile $id');
    throw StateError('no disponible');
  }
}

void main() {
  group('QuoteBrowser', () {
    test('Las cotizaciones de una solicitud se piden por página', () async {
      final reads = FakeQuoteReads();
      final browser = QuoteBrowser(reads, requestId: 'r1');
      await browser.load();
      browser.page.next();
      await browser.load();
      expect(reads.calls, ['quotes r1 0', 'quotes r1 30']);
    });

    test('Sin solicitud se piden las del negocio de la sesión', () async {
      final reads = FakeQuoteReads();
      await QuoteBrowser(reads).load();
      expect(reads.calls, ['quotes null 0']);
    });

    test('El negocio de una cotización se consulta por su id', () async {
      final reads = FakeQuoteReads();
      await expectLater(QuoteBrowser(reads).business('biz'), throwsStateError);
      expect(reads.calls, ['profile biz']);
    });
  });
}
