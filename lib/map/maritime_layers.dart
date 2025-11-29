// Asset loading + building FlutterMap layers + exporting analysis geometry.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'maritime_calculations.dart';

class MaritimeLayersBundle {
  MaritimeLayersBundle({
    required this.seaPolygons,
    required this.coastPolylines,
    required this.countryOutlines,
    required this.seasData,
    required this.coastLinesData,
    required this.countryRingsData,
    this.errorMessages = const [],
  });

  // Render layers
  final List<Polygon> seaPolygons;
  final List<Polyline> coastPolylines;
  final List<Polyline> countryOutlines;

  // Analysis geometry
  final List<SeaShape> seasData;
  final List<List<LatLng>> coastLinesData;
  final List<CountryRing> countryRingsData;

  final List<String> errorMessages;
}

class MaritimeLayersLoader {
  final String seasPath;
  final String coastlinePath;
  final String countriesPath;

  MaritimeLayersLoader({
    this.seasPath = 'assets/data/World_Seas_IHO_v3.json',
    this.coastlinePath = 'assets/data/ne_10m_coastline.json',
    this.countriesPath = 'assets/data/ne_10m_admin_0_countries.json',
  });

  Future<MaritimeLayersBundle> loadAll() async {
    final seaPolys = <Polygon>[];
    final coastLines = <Polyline>[];
    final countryOuts = <Polyline>[];

    final seasData = <SeaShape>[];
    final coastLinesData = <List<LatLng>>[];
    final countryRingsData = <CountryRing>[];

    final errors = <String>[];

    // Seas
    try {
      final raw = await rootBundle.loadString(seasPath);
      final geo = jsonDecode(raw) as Map<String, dynamic>;
      final features = (geo['features'] as List).cast<Map<String, dynamic>>();

      for (final f in features) {
        final props = (f['properties'] as Map<String, dynamic>?);
        final name = (props?['NAME'] ??
            props?['Name'] ??
            props?['name_en'] ??
            props?['name'])
            ?.toString()
            .trim();
        if (name == null || name.isEmpty) continue;

        final geom = f['geometry'] as Map<String, dynamic>?;
        if (geom == null) continue;

        void addRing(List pairs) {
          final ring = _latLngRingFromPairs(pairs);
          seaPolys.add(_polySea(ring));
          seasData.add(SeaShape(name, [ring]));
        }

        final type = geom['type'] as String?;
        final coords = geom['coordinates'];

        if (type == 'Polygon') {
          final rings = (coords as List).cast<List>();
          if (rings.isNotEmpty) addRing(rings.first);
        } else if (type == 'MultiPolygon') {
          final mpRings = <List<LatLng>>[];
          for (final poly in (coords as List)) {
            final rings = (poly as List).cast<List>();
            if (rings.isNotEmpty) {
              final ring = _latLngRingFromPairs(rings.first);
              mpRings.add(ring);
              seaPolys.add(_polySea(ring));
            }
          }
          if (mpRings.isNotEmpty) seasData.add(SeaShape(name, mpRings));
        } else if (type == 'GeometryCollection') {
          final geoms = (geom['geometries'] as List).cast<Map<String, dynamic>>();
          final mpRings = <List<LatLng>>[];
          for (final g in geoms) {
            final t2 = g['type'] as String?;
            final c2 = g['coordinates'];
            if (t2 == 'Polygon') {
              final rings = (c2 as List).cast<List>();
              if (rings.isNotEmpty) {
                final ring = _latLngRingFromPairs(rings.first);
                mpRings.add(ring);
                seaPolys.add(_polySea(ring));
              }
            } else if (t2 == 'MultiPolygon') {
              for (final poly in (c2 as List)) {
                final rings = (poly as List).cast<List>();
                if (rings.isNotEmpty) {
                  final ring = _latLngRingFromPairs(rings.first);
                  mpRings.add(ring);
                  seaPolys.add(_polySea(ring));
                }
              }
            }
          }
          if (mpRings.isNotEmpty) seasData.add(SeaShape(name, mpRings));
        }
      }
    } catch (e) {
      errors.add('Seas load error. Check path: $seasPath\n$e');
    }

    // Coastline
    try {
      final raw = await rootBundle.loadString(coastlinePath);
      final geo = jsonDecode(raw) as Map<String, dynamic>;
      final features = (geo['features'] as List).cast<Map<String, dynamic>>();
      for (final f in features) {
        final geom = f['geometry'] as Map<String, dynamic>?;
        if (geom == null) continue;
        final type = geom['type'] as String?;
        final coords = geom['coordinates'];

        if (type == 'LineString') {
          final pts = _latLngRingFromPairs(coords as List);
          coastLines.add(_polyCoast(pts));
          coastLinesData.add(pts);
        } else if (type == 'MultiLineString') {
          for (final line in (coords as List)) {
            final pts = _latLngRingFromPairs(line as List);
            coastLines.add(_polyCoast(pts));
            coastLinesData.add(pts);
          }
        } else if (type == 'GeometryCollection') {
          for (final gg in (geom['geometries'] as List)) {
            final g = gg as Map<String, dynamic>;
            final t2 = g['type'] as String?;
            final c2 = g['coordinates'];
            if (t2 == 'LineString') {
              final pts = _latLngRingFromPairs(c2 as List);
              coastLines.add(_polyCoast(pts));
              coastLinesData.add(pts);
            } else if (t2 == 'MultiLineString') {
              for (final line in (c2 as List)) {
                final pts = _latLngRingFromPairs(line as List);
                coastLines.add(_polyCoast(pts));
                coastLinesData.add(pts);
              }
            }
          }
        }
      }
    } catch (e) {
      errors.add('Coastline load error. Check path: $coastlinePath\n$e');
    }

    // Countries (outer rings)
    try {
      final raw = await rootBundle.loadString(countriesPath);
      final geo = jsonDecode(raw) as Map<String, dynamic>;
      final features = (geo['features'] as List).cast<Map<String, dynamic>>();

      void addRing(String name, List pairs) {
        final ring = _latLngRingFromPairs(pairs);
        countryOuts.add(_polyCountryOutline(ring));
        countryRingsData.add(CountryRing(name, ring));
      }

      for (final f in features) {
        final props = (f['properties'] as Map<String, dynamic>?) ?? const {};
        final name = (props['ADMIN'] ??
            props['SOVEREIGNT'] ??
            props['NAME'] ??
            props['ADMIN_EN'] ??
            props['name'])
            ?.toString()
            .trim();
        if (name == null || name.isEmpty) continue;

        final geom = f['geometry'] as Map<String, dynamic>?;
        if (geom == null) continue;

        final type = geom['type'] as String?;
        final coords = geom['coordinates'];

        if (type == 'Polygon') {
          final rs = (coords as List).cast<List>();
          if (rs.isNotEmpty) addRing(name, rs.first);
        } else if (type == 'MultiPolygon') {
          for (final poly in (coords as List)) {
            final rs = (poly as List).cast<List>();
            if (rs.isNotEmpty) addRing(name, rs.first);
          }
        } else if (type == 'GeometryCollection') {
          for (final gg in (geom['geometries'] as List)) {
            final g = gg as Map<String, dynamic>;
            final t2 = g['type'] as String?;
            final c2 = g['coordinates'];
            if (t2 == 'Polygon') {
              final rs = (c2 as List).cast<List>();
              if (rs.isNotEmpty) addRing(name, rs.first);
            } else if (t2 == 'MultiPolygon') {
              for (final poly in (c2 as List)) {
                final rs = (poly as List).cast<List>();
                if (rs.isNotEmpty) addRing(name, rs.first);
              }
            }
          }
        }
      }
    } catch (e) {
      errors.add('Countries load error. Check path: $countriesPath\n$e');
    }

    return MaritimeLayersBundle(
      seaPolygons: seaPolys,
      coastPolylines: coastLines,
      countryOutlines: countryOuts,
      seasData: seasData,
      coastLinesData: coastLinesData,
      countryRingsData: countryRingsData,
      errorMessages: errors,
    );
  }

  // ---------- private helpers (parsers + styles) ----------

  static List<LatLng> _latLngRingFromPairs(List pairs) {
    final pts = <LatLng>[];
    for (final p in pairs) {
      final pair = (p as List);
      final lon = GeoCalc.clampLon((pair[0] as num).toDouble()); // [lon, lat]
      final lat = GeoCalc.clampLat((pair[1] as num).toDouble());
      pts.add(LatLng(lat, lon));
    }
    return pts;
  }

  static Polygon _polySea(List<LatLng> ring) => Polygon(
    points: ring,
    color: Colors.blue.withOpacity(0.06),
    borderColor: Colors.blueGrey.withOpacity(0.25),
    borderStrokeWidth: 0.5,
  );

  static Polyline _polyCoast(List<LatLng> pts) => Polyline(
    points: pts,
    strokeWidth: 1.4,
    color: Colors.black87,
  );

  static Polyline _polyCountryOutline(List<LatLng> pts) => Polyline(
    points: pts,
    strokeWidth: 0.9,
    color: Colors.grey.withOpacity(0.9),
  );
}
