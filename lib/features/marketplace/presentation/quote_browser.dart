import '../../../core/domain/models.dart';
import '../domain/quote_reads.dart';
import 'page_cursor.dart';

/// Paged quote list: the quotes received by one request, or, without
/// [requestId], the ones sent by the business of the session.
class QuoteBrowser {
  final QuoteReads reads;
  final String? requestId;
  final page = PageCursor();
  QuoteBrowser(this.reads, {this.requestId});

  Future<List<Quote>> load() =>
      reads.quotes(request: requestId, offset: page.offset);

  Future<Profile> business(String id) => reads.profile(id);
}
