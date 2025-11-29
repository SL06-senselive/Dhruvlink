// lib/pages/maritime_map_page.dart
// UI integration: loads layers, wires analyzer, builds map + info card.

import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'map/maritime_calculations.dart';
import 'map/maritime_layers.dart';

class MaritimeMapPage extends StatefulWidget {
  const MaritimeMapPage({
    super.key,
    required this.lat,
    required this.lon,
    this.initialZoom = 3.5,
  });

  final double lat;
  final double lon;
  final double initialZoom;

  @override
  State<MaritimeMapPage> createState() => _MaritimeMapPageState();
}

class _MaritimeMapPageState extends State<MaritimeMapPage> {
  final MapController _map = MapController();

  late LatLng _cursor;
  MaritimeLayersBundle? _bundle;
  MaritimeAnalyzer? _analyzer;
  MaritimeResult? _result;

  @override
  void initState() {
    super.initState();
    _cursor = GeoCalc.clampLatLng(LatLng(widget.lat, widget.lon));
    _loadAll();
  }

  Future<void> _loadAll() async {
    final loader = MaritimeLayersLoader();
    final bundle = await loader.loadAll();

    final analyzer = MaritimeAnalyzer(
      seas: bundle.seasData,
      coastLines: bundle.coastLinesData,
      countryRings: bundle.countryRingsData,
    );

    final result = analyzer.computeAll(_cursor);

    setState(() {
      _bundle = bundle;
      _analyzer = analyzer;
      _result = result;
    });
  }

  void _recenter() {
    final c = GeoCalc.clampLatLng(LatLng(widget.lat, widget.lon));
    _map.move(c, widget.initialZoom);
    _updateCursor(c);
  }

  void _updateCursor(LatLng c) {
    _cursor = GeoCalc.clampLatLng(c);
    if (_analyzer != null) {
      _result = _analyzer!.computeAll(_cursor);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bundle = _bundle;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Lat/Lon Viewer (Offline)'),
        actions: [
          IconButton(
            tooltip: 'Re-center',
            icon: const Icon(Icons.my_location),
            onPressed: _recenter,
          ),
        ],
      ),
      body: Stack(
        children: [
          if (bundle == null)
            const Center(child: CircularProgressIndicator())
          else
            FlutterMap(
              mapController: _map,
              options: MapOptions(
                initialCenter: _cursor,
                initialZoom: widget.initialZoom,
                crs: const Epsg4326(),
                cameraConstraint: CameraConstraint.contain(
                  // keep just inside the world to avoid 180.0 FP bounds issues
                  bounds: LatLngBounds(
                    LatLng(-85.0, -179.999999),
                    LatLng(85.0, 179.999999),
                  ),
                ),
                onTap: (_, latlng) => _updateCursor(latlng),
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag,
                ),
              ),
              children: [
                // 0) Seas (bottom)
                if (bundle.seaPolygons.isNotEmpty)
                  PolygonLayer(polygons: bundle.seaPolygons),

                // 1) Coastline
                if (bundle.coastPolylines.isNotEmpty)
                  PolylineLayer(
                    polylines: bundle.coastPolylines,
                    drawInSingleWorld: true,
                    cullingMargin: 20,
                    simplificationTolerance: 0.3,
                  ),

                // 2) Country outlines (top)
                if (bundle.countryOutlines.isNotEmpty)
                  PolylineLayer(
                    polylines: bundle.countryOutlines,
                    drawInSingleWorld: true,
                    cullingMargin: 20,
                    simplificationTolerance: 0.4,
                  ),

                // 3) Nearest coastline point (dot)
                if (_result?.nearestCoastPoint != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: _result!.nearestCoastPoint!,
                        width: 10,
                        height: 10,
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.blueAccent,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                        ),
                      ),
                    ],
                  ),

                // 4) Cursor marker
                MarkerLayer(
                  markers: [
                    Marker(
                      point: _cursor,
                      width: 18,
                      height: 18,
                      child: const Icon(Icons.location_on, size: 22),
                    ),
                  ],
                ),
              ],
            ),

          // Lat/Lon chip (top-left)
          Positioned(
            left: 12,
            top: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.9),
                borderRadius: BorderRadius.circular(8),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 6)],
              ),
              child: Text(
                'Lat: ${_cursor.latitude.toStringAsFixed(6)}  |  '
                    'Lon: ${_cursor.longitude.toStringAsFixed(6)}',
                style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
          ),

          // Result card (bottom)
          if (bundle != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Card(
                elevation: 3,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _row('Sea/Ocean', _result?.seaName ?? '—'),
                      _row(
                        'Nearest Coast',
                        _result?.nearestCoastKm != null
                            ? '${_result!.nearestCoastKm!.toStringAsFixed(2)} km'
                            : '—',
                      ),
                      _row('Country', _result?.nearestCoastCountry ?? '—'),
                      if (_result?.nearestCoastPoint != null)
                        _row(
                          'At',
                          '${_result!.nearestCoastPoint!.latitude.toStringAsFixed(5)}, '
                              '${_result!.nearestCoastPoint!.longitude.toStringAsFixed(5)}',
                        ),
                      if (bundle.errorMessages.isNotEmpty) const SizedBox(height: 8),
                      ...bundle.errorMessages.map(
                            (e) => Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            e,
                            style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Tip: tap anywhere to recompute.',
                        style: TextStyle(fontSize: 12, color: Colors.black54),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 160,
            child: Text(k, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          const Text(' : '),
          Expanded(child: Text(v)),
        ],
      ),
    );
  }
}
