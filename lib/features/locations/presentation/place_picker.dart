import 'package:flutter/foundation.dart';
import '../../../core/device/hardware_services.dart';
import '../../../core/domain/models.dart';
import '../domain/place.dart';

/// A candidate remains separate from the saved draft until user confirmation.
/// A reverse lookup describes the candidate; it never snaps the delivery point
/// to the provider's nearest road/building or invents GPS accuracy for a pin.
class PlacePicker extends ChangeNotifier {
  final PlaceGateway places;
  final LocationGateway gps;
  Delivery candidate;
  List<Place> results = [];
  MapSettings mapSettings = const MapSettings();
  bool online = false, busy = false, searched = false, _disposed = false;
  String? error;
  int _selection = 0;
  PlacePicker({
    required Delivery initial,
    required this.places,
    required this.gps,
  }) : candidate = Delivery.fromJson(initial.toJson());

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy || _disposed) return;
    busy = true;
    error = null;
    _notify();
    try {
      await action();
    } catch (e) {
      if (!_disposed) error = e.toString();
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> enableOnline() => _run(() async {
    mapSettings = await places.settings();
    if (_disposed) return;
    online = true;
  });

  Future<void> search(String text) => _run(() async {
    if (!online) {
      throw const FormatException(
        'Activa el mapa y la búsqueda para continuar.',
      );
    }
    results = await places.search(text);
    searched = true;
  });

  void select(Place place) {
    if (_disposed || busy) return;
    _selection++;
    candidate = Delivery(
      reference: place.label,
      latitude: place.latitude,
      longitude: place.longitude,
      capturedAt: DateTime.now(),
    );
    results = [];
    searched = false;
    error = null;
    _notify();
  }

  void move(double latitude, double longitude) {
    if (_disposed || busy) return;
    _selection++;
    candidate = Delivery(
      latitude: latitude,
      longitude: longitude,
      capturedAt: DateTime.now(),
    );
    results = [];
    searched = false;
    error = null;
    _notify();
  }

  Future<void> identify() => _run(() async {
    if (!online || !candidate.hasPoint) return;
    final revision = _selection;
    final place = await places.reverse(
      candidate.latitude!,
      candidate.longitude!,
    );
    if (_disposed || revision != _selection) return;
    if (place == null) {
      error =
          'No se encontró un nombre cercano. Escribe una referencia para ese punto.';
    } else {
      candidate.reference = place.label;
    }
  });

  Future<void> locate() => _run(() async {
    final point = await gps.locate();
    if (_disposed) return;
    _selection++;
    candidate = Delivery.fromJson(point.toJson());
    results = [];
    if (online) {
      final place = await places.reverse(point.latitude!, point.longitude!);
      if (!_disposed && place != null) candidate.reference = place.label;
    }
  });

  Delivery confirm(String reference) {
    if (busy) throw const FormatException('Espera a que termine la consulta.');
    if (!candidate.hasPoint) {
      throw const FormatException(
        'Busca un lugar o toca el mapa para elegir el punto.',
      );
    }
    final text = reference.trim();
    if (text.length < 5 || text.length > 1000) {
      throw const FormatException(
        'Escribe o revisa una referencia de entre 5 y 1000 caracteres.',
      );
    }
    return Delivery.fromJson(candidate.toJson())..reference = text;
  }

  @override
  void dispose() {
    _disposed = true;
    _selection++;
    super.dispose();
  }
}
