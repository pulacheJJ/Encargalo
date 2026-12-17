import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../app/app_state.dart';
import '../../../core/device/hardware_services.dart';
import '../../../core/domain/models.dart';
import '../../../core/widgets/common.dart';
import '../data/cloud_place_repository.dart';
import '../domain/place.dart';
import 'place_picker.dart';

class LocationScreen extends StatefulWidget {
  final Delivery point;
  final bool review;
  final PlaceGateway? places;
  final LocationGateway? gps;
  final TileProvider? tileProvider;
  const LocationScreen(
    this.point, {
    super.key,
    this.review = false,
    this.places,
    this.gps,
    this.tileProvider,
  });
  @override
  State<LocationScreen> createState() => _LocationScreenState();
}

class _LocationScreenState extends State<LocationScreen> {
  late final PlacePicker vm;
  final query = TextEditingController(), reference = TextEditingController();
  final map = MapController();
  TileProvider? _tiles;
  http.Client? _tileClient;
  bool _ready = false, _tileError = false;
  @override
  void initState() {
    super.initState();
    final app = widget.places == null ? context.read<AppState>() : null;
    vm = PlacePicker(
      initial: widget.point,
      places:
          widget.places ??
          CloudPlaceRepository(app!.repository!.api, app.local!, app.owner!),
      gps: widget.gps ?? LocationService(),
    );
    reference.text = vm.candidate.reference;
    vm.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    if (reference.text != vm.candidate.reference) {
      reference.text = vm.candidate.reference;
    }
    setState(() {});
  }

  void _center() {
    if (mounted && _ready && vm.candidate.hasPoint) {
      map.move(LatLng(vm.candidate.latitude!, vm.candidate.longitude!), 17);
    }
  }

  Future<void> _activate() async {
    if (!await confirm(
      context,
      'Mapa y nombres de lugares',
      'El mapa solicita a OpenStreetMap la zona que estás viendo. Al buscar o identificar un punto, el servidor autoriza la consulta y tu dispositivo envía directamente el texto o las coordenadas a Photon (datos OpenStreetMap); estos proveedores también reciben tu IP. Nunca se les envían tus credenciales. No incluyas nombres de personas, teléfonos ni información confidencial. Es una referencia aproximada, no una dirección verificada. Los servicios gratuitos tienen límites. ¿Continuar?',
    )) {
      return;
    }
    if (!mounted) return;
    await vm.enableOnline();
    if (mounted &&
        vm.online &&
        widget.review &&
        vm.candidate.hasPoint &&
        reference.text.trim().isEmpty) {
      await vm.identify();
    }
  }

  TileProvider get _tileProvider {
    if (widget.tileProvider != null) return widget.tileProvider!;
    if (_tiles != null) return _tiles!;
    _tileClient = http.Client();
    return _tiles = NetworkTileProvider(
      httpClient: _tileClient,
      headers: {
        'User-Agent':
            'Encargalo-UNP/1.2 (+https://github.com/pulacheJJ/Encargalo)',
      },
      attemptDecodeOfHttpErrorResponses: false,
      cachingProvider: BuiltInMapCachingProvider.getOrCreateInstance(
        maxCacheSize: 50000000,
        overrideFreshAge: const Duration(days: 7),
      ),
    );
  }

  void _tileFailed() {
    if (_tileError) return;
    _tileError = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _externalMap() async {
    final point = vm.candidate;
    if (!point.hasPoint) return;
    if (!await confirm(
      context,
      'Abrir un mapa externo',
      'Se compartirán este punto y su referencia con la aplicación de mapas elegida. ¿Continuar?',
    )) {
      return;
    }
    final uri = Uri(
      scheme: 'geo',
      path: '${point.latitude},${point.longitude}',
      queryParameters: {
        'q': '${point.latitude},${point.longitude} (${reference.text})',
      },
    );
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      final web = Uri.https('www.openstreetmap.org', '/', {
        'mlat': '${point.latitude}',
        'mlon': '${point.longitude}',
      }).replace(fragment: 'map=17/${point.latitude}/${point.longitude}');
      if (!await launchUrl(web, mode: LaunchMode.externalApplication) &&
          mounted) {
        message(context, 'No hay aplicación disponible para abrir el mapa.');
      }
    }
  }

  @override
  void dispose() {
    vm.removeListener(_changed);
    vm.dispose();
    query.dispose();
    reference.dispose();
    map.dispose();
    _tileClient?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = vm.candidate;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.review ? 'Elige el lugar de entrega' : 'Lugar de entrega',
        ),
      ),
      bottomNavigationBar:
          widget.review
              ? SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: FilledButton.icon(
                    onPressed:
                        vm.busy
                            ? null
                            : () {
                              try {
                                Navigator.pop(
                                  context,
                                  vm.confirm(reference.text),
                                );
                              } catch (e) {
                                message(context, e.toString());
                              }
                            },
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Confirmar este lugar'),
                  ),
                ),
              )
              : null,
      body: PageBody(
        children: [
          SectionTitle(
            widget.review
                ? 'Una dirección que puedas reconocer'
                : 'Punto acordado',
            subtitle:
                widget.review
                    ? 'Busca un lugar o toca el mapa para colocar el marcador. Verifica que corresponda al distrito de tu solicitud.'
                    : 'Referencia privada del acuerdo. El nombre puede ser aproximado.',
          ),
          if (!vm.online)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.map_outlined, size: 44),
                    const SizedBox(height: 12),
                    const Text(
                      'Activa el mapa para ver calles y buscar lugares. Solo se consultará información al usar estas herramientas; no hay rastreo continuo.',
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: vm.busy ? null : _activate,
                      icon: const Icon(Icons.map_outlined),
                      label: const Text('Activar mapa y búsqueda'),
                    ),
                  ],
                ),
              ),
            ),
          if (vm.online) ...[
            if (widget.review) ...[
              const SizedBox(height: 12),
              TextField(
                controller: query,
                enabled: !vm.busy,
                maxLength: 180,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'Buscar lugar en Piura',
                  hintText: 'Ej. Plaza Mayor de Piura',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: IconButton(
                    tooltip: 'Buscar lugar',
                    onPressed: vm.busy ? null : () => vm.search(query.text),
                    icon: const Icon(Icons.arrow_forward),
                  ),
                ),
                onSubmitted: (_) => vm.search(query.text),
              ),
              if (vm.results.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 190),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final place in vm.results)
                        ListTile(
                          leading: const Icon(Icons.place_outlined),
                          title: Text(place.name),
                          subtitle: Text(place.address),
                          onTap:
                              vm.busy
                                  ? null
                                  : () {
                                    FocusScope.of(context).unfocus();
                                    vm.select(place);
                                    _center();
                                  },
                        ),
                    ],
                  ),
                ),
              if (vm.searched &&
                  !vm.busy &&
                  vm.results.isEmpty &&
                  vm.error == null)
                const Text(
                  'Sin resultados. Prueba un nombre más específico, elige el punto en el mapa o escribe una referencia manual.',
                ),
            ],
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: SizedBox(
                height: (MediaQuery.sizeOf(context).height * .42).clamp(
                  240.0,
                  460.0,
                ),
                child: FlutterMap(
                  mapController: map,
                  options: MapOptions(
                    initialCenter:
                        p.hasPoint
                            ? LatLng(p.latitude!, p.longitude!)
                            : const LatLng(-5.1945, -80.6328),
                    initialZoom: p.hasPoint ? 16 : 12,
                    minZoom: 5,
                    maxZoom: 19,
                    onMapReady: () => _ready = true,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                    onTap:
                        widget.review && !vm.busy
                            ? (_, point) =>
                                vm.move(point.latitude, point.longitude)
                            : null,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: vm.mapSettings.tileUrl,
                      tileProvider: _tileProvider,
                      userAgentPackageName: 'pe.edu.unp.encargalo',
                      panBuffer: 0,
                      maxNativeZoom: 19,
                      errorTileCallback: (_, _, _) => _tileFailed(),
                    ),
                    if (p.hasPoint)
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: LatLng(p.latitude!, p.longitude!),
                            width: 48,
                            height: 56,
                            alignment: Alignment.bottomCenter,
                            child: Semantics(
                              label: 'Punto de entrega seleccionado',
                              child: Icon(
                                Icons.location_pin,
                                color: scheme.primary,
                                size: 48,
                              ),
                            ),
                          ),
                        ],
                      ),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: ColoredBox(
                        color: scheme.surface.withValues(alpha: .94),
                        child: InkWell(
                          onTap:
                              () => launchUrl(
                                Uri.parse(
                                  'https://www.openstreetmap.org/copyright',
                                ),
                                mode: LaunchMode.externalApplication,
                              ),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Text(
                              vm.mapSettings.attribution,
                              style: TextStyle(
                                fontSize: 11,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.review)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Toca el mapa para mover el marcador. Después identifica el punto o escribe su referencia.',
                ),
              ),
            if (_tileError)
              const Text(
                'No se cargó parte del mapa. La referencia y el punto se conservan; puedes continuar manualmente o volver a abrirlo con conexión.',
              ),
          ],
          if (vm.busy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: LinearProgressIndicator(),
            ),
          if (vm.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(vm.error!, style: TextStyle(color: scheme.error)),
            ),
          if (widget.review)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed:
                      vm.busy
                          ? null
                          : () async {
                            await vm.locate();
                            _center();
                          },
                  icon: const Icon(Icons.my_location),
                  label: const Text('Usar mi ubicación'),
                ),
                if (vm.online && p.hasPoint)
                  OutlinedButton.icon(
                    onPressed: vm.busy ? null : vm.identify,
                    icon: const Icon(Icons.pin_drop_outlined),
                    label: const Text('Identificar este punto'),
                  ),
              ],
            ),
          const SizedBox(height: 16),
          if (widget.review)
            TextField(
              controller: reference,
              enabled: !vm.busy,
              maxLength: 1000,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Lugar o referencia de entrega',
                helperText:
                    'Revisa el nombre y añade indicaciones de acceso si hacen falta.',
              ),
              onChanged: (text) => vm.candidate.reference = text,
            )
          else
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  p.reference.isEmpty
                      ? 'Sin referencia escrita. Consulta el punto acordado.'
                      : p.reference,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
          if (p.hasPoint)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Detalles del punto'),
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${p.latitude!.toStringAsFixed(6)}, ${p.longitude!.toStringAsFixed(6)}',
                  ),
                  subtitle: Text(
                    p.accuracy == null
                        ? 'Punto elegido en mapa o búsqueda; no es una lectura GPS.'
                        : 'Lectura GPS · precisión ±${p.accuracy!.round()} m${p.approximate ? ' · ubicación aproximada' : ''}',
                  ),
                ),
                Text(
                  'Registro: ${p.capturedAt?.toLocal() ?? 'Sin fecha registrada'}',
                ),
              ],
            ),
          const SizedBox(height: 12),
          const Text(
            'Datos de lugares: Photon · © OpenStreetMap contributors. El nombre cercano no garantiza una dirección exacta. No compartas información confidencial con el buscador.',
          ),
          if (p.hasPoint)
            TextButton.icon(
              onPressed: _externalMap,
              icon: const Icon(Icons.open_in_new),
              label: const Text('Abrir este punto en otra aplicación'),
            ),
        ],
      ),
    );
  }
}
