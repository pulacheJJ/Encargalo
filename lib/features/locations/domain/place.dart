class Place {
  final String id, name, address;
  final double latitude, longitude;
  const Place({
    required this.id,
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
  });
  factory Place.fromJson(Map<String, dynamic> json) {
    final lat = (json['latitude'] as num).toDouble();
    final lon = (json['longitude'] as num).toDouble();
    if (!lat.isFinite || !lon.isFinite || lat.abs() > 90 || lon.abs() > 180) {
      throw const FormatException('Coordenadas del lugar no válidas.');
    }
    return Place(
      id: json['id'] as String,
      name: json['name'] as String,
      address: json['address'] as String,
      latitude: lat,
      longitude: lon,
    );
  }
  String get label =>
      address.isEmpty || address == name ? name : '$name · $address';
}

class MapSettings {
  final String tileUrl, attribution;
  const MapSettings({
    this.tileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    this.attribution = '© OpenStreetMap contributors',
  });
  factory MapSettings.fromJson(Map<String, dynamic> json) {
    final url = json['tile_url'] as String;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        !['{z}', '{x}', '{y}'].every(url.contains)) {
      throw const FormatException('Proveedor de mapas no válido.');
    }
    return MapSettings(
      tileUrl: url,
      attribution: json['attribution'] as String,
    );
  }
}

abstract interface class PlaceGateway {
  Future<MapSettings> settings();
  Future<List<Place>> search(String query);
  Future<Place?> reverse(double latitude, double longitude);
}
