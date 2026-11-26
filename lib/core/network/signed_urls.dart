/// Short-lived private links to stored photos. A link is reused while it is
/// still valid, renewed shortly before it expires, and renewed on demand when
/// the image still fails to load (for example after the device slept and the
/// link expired).
class SignedUrlCache {
  final Future<String> Function(String path) sign;

  /// How long a freshly signed link works.
  final Duration lifetime;

  /// A link this close to expiring is renewed instead of reused.
  final Duration margin;
  final DateTime Function() _now;
  final _links = <String, ({String url, DateTime expires})>{};
  final _pending = <String, Future<String>>{};
  int _generation = 0;

  SignedUrlCache(
    this.sign, {
    this.lifetime = const Duration(minutes: 5),
    this.margin = const Duration(seconds: 45),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  Future<String> url(String path, {bool refresh = false}) {
    final saved = _links[path];
    if (!refresh &&
        saved != null &&
        _now().isBefore(saved.expires.subtract(margin))) {
      return Future.value(saved.url);
    }
    final pending = _pending[path];
    if (pending != null) return pending;
    final generation = _generation;
    final future = sign(path).then((url) {
      // Forgotten while signing (sign-out): the answer is returned but kept.
      if (generation == _generation) {
        _links[path] = (url: url, expires: _now().add(lifetime));
      }
      return url;
    });
    _pending[path] = future;
    // Failures are never cached, so the next call asks again.
    return future.whenComplete(() {
      if (identical(_pending[path], future)) _pending.remove(path);
    });
  }

  void clear() {
    _generation++;
    _links.clear();
    _pending.clear();
  }
}
