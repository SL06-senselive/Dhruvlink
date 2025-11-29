// Pure geometry + analysis (no asset loading, no UI types).
import 'dart:math' as math;
import 'package:latlong2/latlong.dart';

class SeaShape {
  SeaShape(this.name, this.rings);
  final String name;
  /// MultiPolygon (outer rings only). Each ring is a closed line in [LatLng].
  final List<List<LatLng>> rings;
}

class CountryRing {
  CountryRing(this.name, this.ring);
  final String name;
  final List<LatLng> ring;
}

class PointSegDist {
  PointSegDist({required this.meters, required this.onSeg});
  final double meters;
  final LatLng onSeg;
}

class PointRingDist {
  PointRingDist({required this.meters, required this.onRing});
  final double meters;
  final LatLng onRing;
}

class MaritimeResult {
  MaritimeResult({
    required this.cursor,
    this.seaName,
    this.nearestCoastPoint,
    this.nearestCoastKm,
    this.nearestCoastCountry,
  });

  final LatLng cursor;
  final String? seaName;
  final LatLng? nearestCoastPoint;
  final double? nearestCoastKm;
  final String? nearestCoastCountry;
}

class GeoCalc {
  static double metersPerLat() => 111_320.0;
  static double metersPerLonAtLat(double lat) =>
      111_320.0 * math.cos(lat * math.pi / 180.0);

  static double clampLon(double lon) =>
      lon > 180 ? 180 : (lon < -180 ? -180 : lon);

  static double clampLat(double lat) =>
      lat > 90 ? 90 : (lat < -90 ? -90 : lat);

  static LatLng clampLatLng(LatLng ll) =>
      LatLng(clampLat(ll.latitude), clampLon(ll.longitude));

  /// Ray-cast PIP on lon/lat degrees (ring not required to be closed).
  static bool pointInRing(LatLng p, List<LatLng> ring) {
    bool inside = false;
    for (int i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final xi = ring[i].longitude, yi = ring[i].latitude;
      final xj = ring[j].longitude, yj = ring[j].latitude;
      final denom = (yj - yi);
      final intersect = ((yi > p.latitude) != (yj > p.latitude)) &&
          (p.longitude < (xj - xi) * (p.latitude - yi) /
              (denom == 0 ? 1e-12 : denom) +
              xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  static PointSegDist closestPointOnSegmentMeters(
      LatLng p, LatLng a, LatLng b) {
    // local equirectangular projection anchored at p
    double toX(double lon) => metersPerLonAtLat(p.latitude) * (lon - p.longitude);
    double toY(double lat) => metersPerLat() * (lat - p.latitude);

    final ax = toX(a.longitude), ay = toY(a.latitude);
    final bx = toX(b.longitude), by = toY(b.latitude);
    const px = 0.0, py = 0.0;

    final abx = bx - ax, aby = by - ay;
    final apx = px - ax, apy = py - ay;
    final ab2 = abx * abx + aby * aby;

    double t = 0.0;
    if (ab2 > 0) {
      t = (apx * abx + apy * aby) / ab2;
      t = t.clamp(0.0, 1.0);
    }

    final cx = ax + t * abx;
    final cy = ay + t * aby;
    final dx = px - cx, dy = py - cy;
    final dist = math.sqrt(dx * dx + dy * dy);

    double fromX(double x) => p.longitude + x / metersPerLonAtLat(p.latitude);
    double fromY(double y) => p.latitude + y / metersPerLat();

    final cLon = clampLon(fromX(cx));
    final cLat = clampLat(fromY(cy));
    return PointSegDist(meters: dist, onSeg: LatLng(cLat, cLon));
  }

  static PointRingDist distancePointToRingMeters(LatLng p, List<LatLng> ring) {
    if (ring.length < 2) {
      return PointRingDist(
          meters: double.infinity, onRing: ring.isNotEmpty ? ring.first : p);
    }
    double best = double.infinity;
    LatLng bestPt = ring.first;

    for (int i = 0; i < ring.length - 1; i++) {
      final cand = closestPointOnSegmentMeters(p, ring[i], ring[i + 1]);
      if (cand.meters < best) {
        best = cand.meters;
        bestPt = cand.onSeg;
      }
    }
    final lastCand = closestPointOnSegmentMeters(p, ring.last, ring.first);
    if (lastCand.meters < best) {
      best = lastCand.meters;
      bestPt = lastCand.onSeg;
    }
    return PointRingDist(meters: best, onRing: bestPt);
  }
}

/// Stateless analyzer: consumes in-memory geometry, returns results.
class MaritimeAnalyzer {
  MaritimeAnalyzer({
    required List<SeaShape> seas,
    required List<List<LatLng>> coastLines,
    required List<CountryRing> countryRings,
  })  : _seas = seas,
        _coastLines = coastLines,
        _countryRings = countryRings;

  final List<SeaShape> _seas;
  final List<List<LatLng>> _coastLines;
  final List<CountryRing> _countryRings;

  String? whichSea(LatLng p) {
    for (final s in _seas) {
      for (final ring in s.rings) {
        if (GeoCalc.pointInRing(p, ring)) return s.name;
      }
    }
    return null;
  }

  MaritimeResult computeAll(LatLng cursor) {
    final seaName = whichSea(cursor);

    if (_coastLines.isEmpty) {
      return MaritimeResult(cursor: cursor, seaName: seaName);
    }

    double bestMeters = double.infinity;
    LatLng? bestPoint;

    for (final line in _coastLines) {
      for (int i = 0; i < line.length - 1; i++) {
        final cand = GeoCalc.closestPointOnSegmentMeters(cursor, line[i], line[i + 1]);
        if (cand.meters < bestMeters) {
          bestMeters = cand.meters;
          bestPoint = cand.onSeg;
        }
      }
    }

    String? bestCountry;
    if (bestPoint != null && _countryRings.isNotEmpty) {
      double bestToCountry = double.infinity;
      for (final ring in _countryRings) {
        final d = GeoCalc.distancePointToRingMeters(bestPoint, ring.ring).meters;
        if (d < bestToCountry) {
          bestToCountry = d;
          bestCountry = ring.name;
        }
      }
    }

    return MaritimeResult(
      cursor: cursor,
      seaName: seaName,
      nearestCoastPoint: bestPoint,
      nearestCoastKm: bestMeters.isFinite ? bestMeters / 1000.0 : null,
      nearestCoastCountry: bestCountry,
    );
  }
}
