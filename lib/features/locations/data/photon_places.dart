import '../domain/place.dart';

/// Normalizes only public OSM fields. No invented addresses or coordinates.
List<Place> photonPlaces(dynamic payload) {
  if (payload is! Map || payload['features'] is! List) {
    throw const FormatException('Respuesta de lugares no válida.');
  }
  final result = <Place>[];
  final seen = <String>{};
  String text(dynamic value) =>
      value is String
          ? value.trim().substring(0, value.trim().length.clamp(0, 200))
          : '';
  for (final feature in (payload['features'] as List).take(12)) {
    if (feature is! Map) continue;
    final p = feature['properties'], geometry = feature['geometry'];
    if (p is! Map || geometry is! Map || geometry['type'] != 'Point') continue;
    final c = geometry['coordinates'];
    if (c is! List || c.length != 2 || c[0] is! num || c[1] is! num) continue;
    final lat = (c[1] as num).toDouble(), lon = (c[0] as num).toDouble();
    if (!lat.isFinite ||
        !lon.isFinite ||
        lat < -18.5 ||
        lat > .1 ||
        lon < -82 ||
        lon > -68) {
      continue;
    }
    if (p['countrycode'] != null && '${p['countrycode']}'.toUpperCase() != 'PE') {
      continue;
    }
    final street = [
      text(p['street']),
      text(p['housenumber']),
    ].where((v) => v.isNotEmpty).join(' ');
    final names = [
      text(p['name']),
      street,
      text(p['district']),
      text(p['city']),
      text(p['county']),
    ];
    final name = names.where((v) => v.isNotEmpty).firstOrNull;
    if (name == null) continue;
    final address = [
      street,
      text(p['district']),
      text(p['city']),
      text(p['county']),
      text(p['state']),
      text(p['country']),
    ].where((v) => v.isNotEmpty && v != name).toSet().join(', ');
    final id = '${p['osm_type'] ?? 'place'}:${p['osm_id'] ?? '$lat:$lon'}';
    if (!seen.add(id)) continue;
    result.add(
      Place(
        id: id,
        name: name,
        address: address.substring(0, address.length.clamp(0, 750)),
        latitude: lat,
        longitude: lon,
      ),
    );
  }
  return result;
}
