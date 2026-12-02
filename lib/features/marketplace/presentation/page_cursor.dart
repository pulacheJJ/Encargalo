/// Position inside a list that the cloud returns in pages.
class PageCursor {
  /// Must match the page limit requested by MarketRepository.
  static const size = 30;
  int offset = 0;
  int get number => offset ~/ size + 1;
  bool get hasPrevious => offset > 0;

  /// A full page means there may be another one after it.
  bool hasNext(int count) => count >= size;
  void next() => offset += size;
  void previous() => offset -= size;
  void reset() => offset = 0;
}
