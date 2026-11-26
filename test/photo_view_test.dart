import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:encargalo/app/app_state.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/core/network/api_client.dart';
import 'package:encargalo/core/widgets/common.dart';
import 'package:encargalo/features/marketplace/data/market_repository.dart';

class PhotoMarket extends MarketRepository {
  final calls = <bool>[];
  PhotoMarket()
    : super(
        ApiClient(
          baseUrl: 'https://fixture.invalid',
          publicKey: 'fixture',
          token: () async => 'fixture.token.value',
          client: MockClient((_) async => http.Response('[]', 200)),
        ),
        SupabaseClient(
          'https://fixture.invalid',
          'fixture',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );
  @override
  Future<String> imageUrl(Photo p, {bool refresh = false}) async {
    calls.add(refresh);
    return 'https://fixture.invalid/${p.objectPath}?token=${calls.length}';
  }
}

// flutter_test answers every HTTP request with status 400, so the image always
// fails to load: exactly the situation of an expired private link.
void main() {
  Future<PhotoMarket> mount(WidgetTester tester, Photo photo) async {
    final market = PhotoMarket();
    final app =
        AppState()
          ..loading = false
          ..repository = market;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
          home: Scaffold(body: PhotoView(photo, zoom: false)),
        ),
      ),
    );
    return market;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
    }
  }

  testWidgets('Si el enlace falla se renueva una vez solo y luego se ofrece reintentar', (
    tester,
  ) async {
    final market = await mount(
      tester,
      Photo(id: 'p1', objectPath: 'ana/r1/p1.jpg', bytes: 10),
    );
    await settle(tester);
    expect(market.calls, [false, true]);
    expect(find.text('Reintentar'), findsOneWidget);
  });

  testWidgets('Reintentar pide otro enlace nuevo', (tester) async {
    final market = await mount(
      tester,
      Photo(id: 'p1', objectPath: 'ana/r1/p1.jpg', bytes: 10),
    );
    await settle(tester);
    await tester.tap(find.text('Reintentar'));
    await settle(tester);
    expect(market.calls, [false, true, true]);
    expect(find.text('Reintentar'), findsOneWidget);
  });

  testWidgets('Una foto sin archivo en la nube no ofrece reintentar', (tester) async {
    final market = await mount(tester, Photo(id: 'p2', bytes: 10));
    await settle(tester);
    expect(market.calls, isEmpty);
    expect(find.text('Reintentar'), findsNothing);
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
  });
}
