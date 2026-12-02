import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:encargalo/core/network/signed_urls.dart';

void main() {
  late DateTime clock;
  late List<String> signed;
  late Future<String> Function(String) sign;
  SignedUrlCache cache() => SignedUrlCache(
    (path) => sign(path),
    lifetime: const Duration(minutes: 5),
    margin: const Duration(seconds: 45),
    now: () => clock,
  );

  setUp(() {
    clock = DateTime(2026, 11, 25, 10);
    signed = [];
    sign = (path) async {
      signed.add(path);
      return 'https://files/$path?token=${signed.length}';
    };
  });

  test('Reutiliza el enlace mientras siga vigente', () async {
    final urls = cache();
    final first = await urls.url('ana/r1/a.jpg');
    clock = clock.add(const Duration(minutes: 4));
    expect(await urls.url('ana/r1/a.jpg'), first);
    expect(signed.length, 1);
  });

  test('Renueva el enlace poco antes de que caduque', () async {
    final urls = cache();
    final first = await urls.url('ana/r1/a.jpg');
    clock = clock.add(const Duration(minutes: 4, seconds: 20));
    final second = await urls.url('ana/r1/a.jpg');
    expect(second, isNot(first));
    expect(signed.length, 2);
  });

  test('Forzar la renovación pide un enlace nuevo aunque el anterior sirva', () async {
    final urls = cache();
    final first = await urls.url('ana/r1/a.jpg');
    final second = await urls.url('ana/r1/a.jpg', refresh: true);
    expect(second, isNot(first));
    expect(await urls.url('ana/r1/a.jpg'), second);
    expect(signed.length, 2);
  });

  test('Dos pedidos a la vez comparten una sola firma', () async {
    final gate = Completer<String>();
    sign = (path) {
      signed.add(path);
      return gate.future;
    };
    final urls = cache();
    final a = urls.url('ana/r1/a.jpg');
    final b = urls.url('ana/r1/a.jpg');
    gate.complete('https://files/ok');
    expect(await a, 'https://files/ok');
    expect(await b, 'https://files/ok');
    expect(signed.length, 1);
  });

  test('Un fallo al firmar no se guarda y el siguiente intento vuelve a pedir', () async {
    var fail = true;
    sign = (path) async {
      signed.add(path);
      if (fail) throw StateError('sin conexión');
      return 'https://files/ok';
    };
    final urls = cache();
    await expectLater(urls.url('ana/r1/a.jpg'), throwsStateError);
    fail = false;
    expect(await urls.url('ana/r1/a.jpg'), 'https://files/ok');
    expect(signed.length, 2);
  });

  test('Cada foto tiene su propio enlace', () async {
    final urls = cache();
    final a = await urls.url('ana/r1/a.jpg');
    final b = await urls.url('ana/r1/b.jpg');
    expect(a, isNot(b));
    expect(signed, ['ana/r1/a.jpg', 'ana/r1/b.jpg']);
  });

  test('Al olvidar los enlaces no se conserva una firma que llegó tarde', () async {
    final gate = Completer<String>();
    sign = (path) {
      signed.add(path);
      return signed.length == 1 ? gate.future : Future.value('https://files/nuevo');
    };
    final urls = cache();
    final late = urls.url('ana/r1/a.jpg');
    urls.clear();
    gate.complete('https://files/viejo');
    expect(await late, 'https://files/viejo');
    expect(await urls.url('ana/r1/a.jpg'), 'https://files/nuevo');
  });
}
