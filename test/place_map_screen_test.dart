import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:encargalo/app/theme.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/features/locations/presentation/delivery_map_screen.dart';
import 'place_picker_test.dart' show PlacesFixture, GpsFixture;

class FixtureTiles extends TileProvider {
  // Test-only transparent tile: never download a map to execute widget tests.
  @override
  ImageProvider getImage(
    TileCoordinates coordinates,
    TileLayer options,
  ) => MemoryImage(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4//8/AwAI/AL+p5qgoAAAAABJRU5ErkJggg==',
    ),
  );
}

void main() {
  for (final width in [360.0, 390.0, 430.0]) {
    testWidgets(
      'Mapa de entrega a $width px: consentimiento, lugar y confirmación',
      (tester) async {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final places = PlacesFixture();
        Delivery? result;
        await tester.pumpWidget(
          MaterialApp(
            theme: appTheme(Brightness.light),
            builder:
                (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: const TextScaler.linear(1.3)),
                  child: child!,
                ),
            home: Scaffold(
              body: Builder(
                builder:
                    (context) => TextButton(
                      onPressed: () async {
                        result = await Navigator.push<Delivery>(
                          context,
                          MaterialPageRoute(
                            builder:
                                (_) => LocationScreen(
                                  Delivery(),
                                  review: true,
                                  places: places,
                                  gps: GpsFixture(),
                                  tileProvider: FixtureTiles(),
                                ),
                          ),
                        );
                      },
                      child: const Text('Elegir lugar'),
                    ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Elegir lugar'));
        await tester.pumpAndSettle();
        expect(find.byType(FlutterMap), findsNothing);
        expect(places.calls, 0);
        await tester.tap(find.text('Activar mapa y búsqueda'));
        await tester.pumpAndSettle();
        expect(find.text('Mapa y nombres de lugares'), findsOneWidget);
        expect(find.byType(FlutterMap), findsNothing);
        await tester.tap(find.text('Confirmar'));
        await tester.pumpAndSettle();
        expect(find.byType(FlutterMap), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextField, 'Buscar lugar en Piura'),
          'Plaza Mayor de Piura',
        );
        await tester.tap(find.byTooltip('Buscar lugar'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'Plaza Mayor de Piura'));
        await tester.pumpAndSettle();
        expect(find.byType(MarkerLayer), findsOneWidget);
        expect(find.textContaining('OpenStreetMap'), findsWidgets);
        final field = tester.widget<TextField>(
          find.widgetWithText(TextField, 'Lugar o referencia de entrega'),
        );
        expect(field.controller!.text, contains('Plaza Mayor de Piura'));
        await tester.tap(find.text('Confirmar este lugar'));
        await tester.pumpAndSettle();
        expect(result!.reference, contains('Plaza Mayor'));
        expect(result!.accuracy, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'Teclado y fallo del proveedor conservan punto y referencia manual',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final places = PlacesFixture()..fail = true;
      await tester.pumpWidget(
        MaterialApp(
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              ),
          home: LocationScreen(
            Delivery(
              reference: 'Frente a la catedral',
              latitude: -5.1971,
              longitude: -80.6266,
              accuracy: 9,
              capturedAt: DateTime(2026),
            ),
            review: true,
            places: places,
            gps: GpsFixture(),
            tileProvider: FixtureTiles(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Activar mapa y búsqueda'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Activar mapa y búsqueda'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final search = find.widgetWithText(TextField, 'Buscar lugar en Piura');
      await tester.ensureVisible(search);
      await tester.pumpAndSettle();
      await tester.enterText(search, 'Hospital Santa Rosa');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      final reference = find.widgetWithText(
        TextField,
        'Lugar o referencia de entrega',
      );
      await tester.ensureVisible(reference);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(reference).controller!.text,
        'Frente a la catedral',
      );
      expect(find.textContaining('Proveedor no disponible'), findsOneWidget);
      expect(find.byType(MarkerLayer), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Se puede confirmar un GPS con referencia manual sin consultar proveedores',
    (tester) async {
      final places = PlacesFixture();
      await tester.pumpWidget(
        MaterialApp(
          home: LocationScreen(
            Delivery(
              reference: 'Frente a la catedral',
              latitude: -5.1971,
              longitude: -80.6266,
              accuracy: 9,
              capturedAt: DateTime(2026),
            ),
            review: true,
            places: places,
            gps: GpsFixture(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(places.calls, 0);
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.text('Confirmar este lugar'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
