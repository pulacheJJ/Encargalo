import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../../core/network/api_client.dart';
import '../../../core/storage/local_database.dart';
import '../domain/place.dart';
import 'photon_places.dart';

/// Explicit user searches only. No autocomplete or background GPS stream.
/// Cloud authorizes/bounds each lookup and globally throttles it. Photon is
/// queried directly, without forwarding any Encargalo credentials to it.
class CloudPlaceRepository implements PlaceGateway {
  final ApiClient api;
  final LocalDatabase local;
  final String owner;
  final http.Client? providerClient;
  final _memory = <String, List<Place>>{};
  CloudPlaceRepository(this.api, this.local, this.owner, {this.providerClient});

  Future<List<Place>> _places(
    String action,
    Map<String, String> parameters,
  ) async {
    final key = '$action:${jsonEncode(parameters)}';
    if (_memory.containsKey(key)) return List.of(_memory[key]!);
    final access = await api.send(
      'GET',
      'functions/v1/geocode',
      query: {'mode': 'place_access', 'action': action, ...parameters},
      expectedSubject: owner,
    );
    final uri = Uri.parse(access['provider_url'] as String);
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.host.isEmpty) {
      throw const FormatException('Proveedor de lugares no válido.');
    }
    // Separate HTTP client: never reuse ApiClient headers (JWT/apikey).
    const headers = {
      'Accept': 'application/json',
      'User-Agent':
          'Encargalo-UNP/1.2 (+https://github.com/pulacheJJ/Encargalo)',
    };
    final response = await (providerClient?.get(uri, headers: headers) ??
            http.get(uri, headers: headers))
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw const FormatException(
        'No se pudo consultar el lugar. Conserva el punto y escribe una referencia manual.',
      );
    }
    final places = photonPlaces(jsonDecode(utf8.decode(response.bodyBytes)));
    if (_memory.length >= 30) _memory.remove(_memory.keys.first);
    _memory[key] = places;
    return List.of(places);
  }

  Future<Map<String, dynamic>> _query(
    String mode,
    Map<String, String> parameters,
  ) async {
    // Only public tile configuration is persisted here. Search/reverse
    // coordinates and typed addresses are not retained as extra local history.
    const key = 'map-settings:v1';
    final copy = mode == 'map_config' ? await local.cached(key) : null;
    if (copy != null) return Map<String, dynamic>.from(jsonDecode(copy));
    final response = await api.send(
      'GET',
      'functions/v1/geocode',
      query: {'mode': mode, ...parameters},
      expectedSubject: owner,
    );
    final result = Map<String, dynamic>.from(response as Map);
    if (mode == 'map_config') {
      await local.cache(key, jsonEncode(result), const Duration(days: 1));
    }
    return result;
  }

  @override
  Future<MapSettings> settings() async =>
      MapSettings.fromJson(await _query('map_config', {}));
  @override
  Future<List<Place>> search(String query) async {
    final text = query.trim();
    if (text.length < 3 || text.length > 180) {
      throw const FormatException(
        'Escribe entre 3 y 180 caracteres para buscar.',
      );
    }
    return _places('place_search', {'q': text});
  }

  @override
  Future<Place?> reverse(double latitude, double longitude) async {
    final rows = await _places('reverse', {
      'lat': latitude.toStringAsFixed(6),
      'lon': longitude.toStringAsFixed(6),
    });
    return rows.firstOrNull;
  }
}
