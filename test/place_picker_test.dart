import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:encargalo/core/device/hardware_services.dart';
import 'package:encargalo/core/domain/models.dart';
import 'package:encargalo/features/locations/domain/place.dart';
import 'package:encargalo/features/locations/presentation/place_picker.dart';

const plaza = Place(
  id: 'fixture-place',
  name: 'Plaza Mayor de Piura',
  address: 'Piura, Perú',
  latitude: -5.1971,
  longitude: -80.6266,
);

class PlacesFixture implements PlaceGateway {
  int calls = 0;
  bool fail = false;
  List<Place> results = [plaza];
  Completer<Place?>? pending;
  @override
  Future<MapSettings> settings() async {
    calls++;
    return const MapSettings();
  }

  @override
  Future<List<Place>> search(String query) async {
    calls++;
    if (fail) throw StateError('Proveedor no disponible');
    return results;
  }

  @override
  Future<Place?> reverse(double latitude, double longitude) async {
    calls++;
    if (fail) throw StateError('Proveedor no disponible');
    return pending?.future ??
        Future.value(results.isEmpty ? null : results.first);
  }
}

class GpsFixture implements LocationGateway {
  @override
  Future<Delivery> locate() async => Delivery(
    latitude: -5.19715,
    longitude: -80.62665,
    accuracy: 8,
    capturedAt: DateTime(2026),
    approximate: true,
  );
}

void main() {
  late PlacesFixture places;
  late Delivery original;
  late PlacePicker vm;
  setUp(() {
    places = PlacesFixture();
    original = Delivery(reference: 'Referencia que ya estaba guardada');
    vm = PlacePicker(initial: original, places: places, gps: GpsFixture());
  });
  tearDown(() => vm.dispose());
  test(
    'Abrir el selector no transmite búsquedas ni GPS sin consentimiento',
    () async {
      expect(places.calls, 0);
      await vm.search('Piura');
      expect(places.calls, 0);
      expect(vm.error, isNotNull);
    },
  );
  test(
    'Elegir un resultado muestra nombre y conserva coordenadas sin inventar precisión',
    () async {
      await vm.enableOnline();
      await vm.search('Plaza Mayor de Piura');
      vm.select(vm.results.single);
      final result = vm.confirm(vm.candidate.reference);
      expect(result.reference, contains('Plaza Mayor de Piura'));
      expect(result.latitude, plaza.latitude);
      expect(result.longitude, plaza.longitude);
      expect(result.accuracy, isNull);
      expect(result.capturedAt, isNotNull);
      expect(original.hasPoint, isFalse);
      expect(original.reference, 'Referencia que ya estaba guardada');
    },
  );
  test(
    'Mover el pin borra la etiqueta anterior para no atribuirla a otro lugar',
    () {
      vm.select(plaza);
      vm.move(-5.20, -80.64);
      expect(vm.candidate.reference, isEmpty);
      expect(vm.candidate.accuracy, isNull);
      expect(() => vm.confirm(''), throwsFormatException);
    },
  );
  test(
    'Identificar un punto no lo desplaza a la coordenada de la calle cercana',
    () async {
      await vm.enableOnline();
      vm.move(-5.19715, -80.62665);
      await vm.identify();
      expect(vm.candidate.latitude, -5.19715);
      expect(vm.candidate.longitude, -80.62665);
      expect(vm.candidate.reference, contains('Plaza Mayor'));
    },
  );
  test(
    'GPS y nombre cercano conservan precisión y permiso aproximado reales',
    () async {
      await vm.enableOnline();
      await vm.locate();
      expect(vm.candidate.latitude, -5.19715);
      expect(vm.candidate.accuracy, 8);
      expect(vm.candidate.approximate, isTrue);
      expect(vm.candidate.reference, contains('Plaza Mayor'));
    },
  );
  test(
    'Si falla el proveedor se conserva el GPS y se puede confirmar referencia manual',
    () async {
      await vm.enableOnline();
      places.fail = true;
      await vm.locate();
      expect(vm.error, isNotNull);
      expect(vm.candidate.accuracy, 8);
      final result = vm.confirm('Referencia manual frente a la plaza');
      expect(result.hasPoint, isTrue);
      expect(result.reference, startsWith('Referencia manual'));
    },
  );
  test('Sin resultados no se inventa un nombre de lugar', () async {
    await vm.enableOnline();
    places.results = [];
    vm.move(-5.19, -80.63);
    await vm.identify();
    expect(vm.candidate.reference, isEmpty);
    expect(vm.error, isNotNull);
    await vm.search('Lugar inexistente');
    expect(vm.results, isEmpty);
    expect(vm.searched, isTrue);
  });
  test('No se confirma mientras una identificación sigue pendiente', () async {
    await vm.enableOnline();
    vm.move(-5.19, -80.63);
    places.pending = Completer<Place?>();
    final waiting = vm.identify();
    expect(vm.busy, isTrue);
    expect(() => vm.confirm('Referencia manual'), throwsFormatException);
    places.pending!.complete(plaza);
    await waiting;
    expect(vm.busy, isFalse);
  });
  test(
    'Cerrar el selector durante una consulta no notifica a widgets destruidos',
    () async {
      await vm.enableOnline();
      vm.move(-5.19, -80.63);
      places.pending = Completer<Place?>();
      final waiting = vm.identify();
      final other = vm;
      vm = PlacePicker(initial: Delivery(), places: places, gps: GpsFixture());
      other.dispose();
      places.pending!.complete(plaza);
      await waiting;
    },
  );
  test(
    'El resultado confirmado y su nombre sobreviven al contrato local/remoto',
    () {
      vm.select(plaza);
      final delivery = vm.confirm(plaza.label);
      final draft = RequestDraft(
        id: 'fixture',
        ownerId: 'fixture-owner',
        delivery: delivery,
      );
      final reopened = RequestDraft.fromLocal(draft.toLocal());
      expect(reopened.delivery.reference, plaza.label);
      expect(reopened.delivery.latitude, plaza.latitude);
      expect((draft.toRemote()['delivery'] as Json)['reference'], plaza.label);
    },
  );
  test('Una configuración insegura de cartografía se rechaza', () {
    expect(
      () => MapSettings.fromJson({
        'tile_url': 'http://tiles.invalid/{z}/{x}/{y}.png',
        'attribution': 'Fixture',
      }),
      throwsFormatException,
    );
    expect(
      () => MapSettings.fromJson({
        'tile_url': 'https://tiles.invalid/plain.png',
        'attribution': 'Fixture',
      }),
      throwsFormatException,
    );
  });
}
