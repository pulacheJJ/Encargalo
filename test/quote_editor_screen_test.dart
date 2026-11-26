import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:encargalo/app/app_state.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/core/storage/local_database.dart';
import 'package:encargalo/features/marketplace/presentation/market_screens.dart';

// Wiring of QuoteEditorScreen to its controller. It deliberately uses the
// default Material theme: lib/app/theme.dart is not needed to prove the wiring.
void main() {
  sqfliteFfiInit();
  final request = RequestItem.fromJson({
    'id': 'req1',
    'owner_id': 'client',
    'title': '30 polos',
    'detail': 'Polos morados',
    'category_id': 'estampado',
    'district': 'Castilla',
    'status': 'open',
    'quantity': 30,
    'version': 1,
    'desired_date': '2099-12-01',
  });

  testWidgets('La pantalla guarda el borrador al escribir y lo recupera al volver', (
    tester,
  ) async {
    late LocalDatabase local;
    await tester.runAsync(() async {
      local = LocalDatabase(
        await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(
            version: 2,
            onCreate: LocalDatabase.create,
          ),
        ),
      );
    });
    final app =
        AppState()
          ..loading = false
          ..profile = Profile.fromJson({
            'id': 'owner',
            'role': 'negocio',
            'name': 'Taller Uno',
            'district': 'Castilla',
            'description': '',
            'categories': ['estampado'],
          })
          ..local = local;
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pump();
    }

    Future<void> mount() async {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(home: QuoteEditorScreen(request)),
        ),
      );
      await settle();
    }

    await mount();
    expect(find.text('Se recuperó un borrador local. Aún no está enviado.'), findsNothing);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), '200');
    await tester.enterText(fields.at(2), 'Cinco días hábiles');
    await settle();
    final saved = await tester.runAsync(
      () => local.cached(quoteDraftKey('owner', 'req1')),
    );
    expect(saved, isNotNull);

    await tester.pumpWidget(const SizedBox());
    await mount();
    expect(find.text('Se recuperó un borrador local. Aún no está enviado.'), findsOneWidget);
    expect(tester.widget<TextFormField>(fields.at(0)).controller!.text, '200');
    expect(tester.widget<TextFormField>(fields.at(2)).controller!.text, 'Cinco días hábiles');

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => local.db.close());
  });
}
