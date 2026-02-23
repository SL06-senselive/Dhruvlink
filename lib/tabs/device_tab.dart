// lib/tabs/device_tab.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../widgets/device_header_card.dart';
import '../utils/ble_decoders.dart' show GnssReading;
import '../maritime_map_page.dart';
import '../utils/satcom_decoders.dart';


class DeviceTab extends StatelessWidget {
  const DeviceTab({
    super.key,
    required this.name,
    required this.id,
    required this.rssi,
    required this.connected,
    required this.gnss,
    required this.gnssUuid,
    this.gnssText,
    this.satcomLocationPayload, // NEW
    this.onReloadGnss,
  });

  final String name;
  final String id;
  final int? rssi;
  final bool connected;
  final GnssReading? gnss; // fallback support
  final Guid? gnssUuid;
  final String? gnssText;  // NEW

  final VoidCallback? onReloadGnss;
  final List<int>? satcomLocationPayload;

  @override
  Widget build(BuildContext context) {
    // Parse priority: 1) gnssText, 2) fallback GnssReading
    final parsed = _parseGnss(satcomLocationPayload,gnssText, gnss);
    final bool isSatcom =
        satcomLocationPayload != null && satcomLocationPayload!.length == 14;




    final theme = Theme.of(context);
    final latDec = parsed.latStr ?? '—';
    final lonDec = parsed.lonStr ?? '—';
    final altStr = parsed.altStr ?? '—';

    final latDms = (parsed.lat != null) ? _toDms(parsed.lat!, isLon: false) : '—';
    final lonDms = (parsed.lon != null) ? _toDms(parsed.lon!, isLon: true) : '—';
    final canOpenMap = parsed.lat != null && parsed.lon != null;
    final canReload = connected && gnssUuid != null && onReloadGnss != null; // <-- NEW

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DeviceHeaderCard(
          name: name,
          id: id,
          rssi: rssi,
          connected: connected,
        ),
        const SizedBox(height: 16),

        // GNSS Card
        Card(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Responsive header (avoids overflow)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(Icons.public, color: theme.colorScheme.primary),
                    Text(
                      'GNSS',
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    _gnssStatusChip(context, ok: canOpenMap),
                    // ---- NEW: small reload icon button ----
                    IconButton(
                      tooltip: 'Reload GNSS',
                      onPressed: canReload ? onReloadGnss : null,
                      icon: const Icon(Icons.refresh, size: 20),
                      visualDensity: VisualDensity.compact,
                    ),
                    OutlinedButton.icon(
                      onPressed: canOpenMap
                          ? () => _copyLatLon(context, parsed.lat!, parsed.lon!)
                          : null,
                      icon: const Icon(Icons.copy, size: 18),
                      label: const Text('Copy'),
                    ),
                    FilledButton.icon(
                      onPressed: canOpenMap
                          ? () => _openMap(context, parsed.lat!, parsed.lon!)
                          : null,
                      icon: const Icon(Icons.map, size: 18),
                      label: const Text('Open Map'),
                    ),
                  ],
                ),

                const SizedBox(height: 14),

                // Big Lat / Lon blocks (Lat first)
                Row(
                  children: [
                    Expanded(
                      child: _bigMetric(
                        context,
                        label: 'Latitude',
                        primary: latDec,     // decimal
                        secondary: latDms,   // DMS
                        icon: Icons.place,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _bigMetric(
                        context,
                        label: 'Longitude',
                        primary: lonDec,
                        secondary: lonDms,
                        icon: Icons.explore,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                // Alt only (Time removed per request)
                _pillMetric(
                  context,
                  icon: Icons.height,
                  label: 'Altitude',
                  value: altStr,
                ),

                const SizedBox(height: 12),

                _pillMetric(
                  context,
                  icon: Icons.explore,
                  label: 'Heading',
                  value: parsed.headingStr ?? '—',
                ),

                const SizedBox(height: 8),

                _pillMetric(
                  context,
                  icon: Icons.speed,
                  label: 'Speed',
                  value: parsed.speedStr ?? '—',
                ),

                const SizedBox(height: 8),

                _pillMetric(
                  context,
                  icon: Icons.schedule,
                  label: 'Timestamp (UTC)',
                  value: parsed.timeStr ?? '—',
                ),


                // if (gnssUuid != null) ...[
                //   const SizedBox(height: 10),
                //   Text(
                //     gnssUuid.toString(),
                //     style: theme.textTheme.labelSmall?.copyWith(
                //       color: theme.colorScheme.onSurfaceVariant,
                //     ),
                //   ),
                // ],
                const SizedBox(height: 10),
                Text(
                  isSatcom ? 'a032' : 'a031',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),

              ],
            ),
          ),
        ),
      ],
    );
  }

  // ====== building blocks ======

  Widget _bigMetric(
      BuildContext context, {
        required String label,
        required String primary,   // decimal
        required String secondary, // DMS
        required IconData icon,
      }) {
    final t = Theme.of(context);
    final c = t.colorScheme;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceVariant.withOpacity(0.55),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 18, color: c.primary),
            const SizedBox(width: 6),
            Text(label, style: t.textTheme.labelSmall),
          ]),
          const SizedBox(height: 8),
          Text(
            primary, // decimal degrees
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            secondary, // DMS
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _pillMetric(
      BuildContext context, {
        required IconData icon,
        required String label,
        required String value,
      }) {
    final t = Theme.of(context);
    final c = t.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: c.surfaceVariant.withOpacity(0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: c.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: t.textTheme.labelSmall),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ====== helpers ======

  void _openMap(BuildContext context, double lat, double lon) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MaritimeMapPage(lat: lat, lon: lon),
      ),
    );
  }

  Widget _gnssStatusChip(BuildContext context, {required bool ok}) {
    final c = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: (ok ? Colors.green : Colors.orange).withOpacity(0.15),
        borderRadius: BorderRadius.circular(999),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(ok ? Icons.check_circle : Icons.gps_off,
              size: 16, color: ok ? Colors.green : Colors.orange),
          const SizedBox(width: 6),
          Text(
            ok ? 'GNSS ✓' : 'GNSS —',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: ok ? Colors.green[800] : Colors.orange[800],
            ),
          ),
        ],
      ),
    );
  }

  String _toDms(double deg, {required bool isLon}) {
    final hemi = isLon ? (deg >= 0 ? 'E' : 'W') : (deg >= 0 ? 'N' : 'S');
    final abs = deg.abs();
    final d = abs.floor();
    final minFull = (abs - d) * 60.0;
    final m = minFull.floor();
    final s = ((minFull - m) * 60.0);
    return '$d° $m\' ${s.toStringAsFixed(2)}" $hemi';
  }

  Future<void> _copyLatLon(BuildContext context, double lat, double lon) async {
    final text = '${lat.toStringAsFixed(7)}, ${lon.toStringAsFixed(7)}';
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied: $text')),
    );
    HapticFeedback.selectionClick();
  }

  // ====== parsing ======

  /// Parses "LAT:xx,LON:yy,ALT:zz" string if provided; else falls back to GnssReading.
  _ParsedGnss _parseGnss(List<int>? satcomPayload, String? ascii, GnssReading? fallback) {
    // ---- 1) SatCom 14-byte payload ----
    if (satcomPayload != null && satcomPayload.length == 14) {
      try {
        final loc = decodeSatcomLocation(satcomPayload);
        return _ParsedGnss(
          lat: loc.latitude,
          lon: loc.longitude,
          latStr: loc.latitude.toStringAsFixed(7),
          lonStr: loc.longitude.toStringAsFixed(7),
          headingStr: '${loc.headingDeg.toStringAsFixed(1)}°',
          speedStr: '${loc.speedKnots.toStringAsFixed(1)} kn',
          timeStr: loc.timestampUtc.toIso8601String(),
        );
      } catch (_) {}
    }

    // ---- 2) ASCII fallback ----
    if (ascii != null && ascii.trim().isNotEmpty) {
      final r = RegExp(
        r'LAT\s*:\s*([+-]?\d+(?:\.\d+)?)\s*,\s*LON\s*:\s*([+-]?\d+(?:\.\d+)?)\s*,\s*ALT\s*:\s*([+-]?\d+(?:\.\d+)?)',
        caseSensitive: false,
      );
      final m = r.firstMatch(ascii);
      if (m != null) {
        final lat = double.tryParse(m.group(1)!);
        final lon = double.tryParse(m.group(2)!);
        final alt = double.tryParse(m.group(3)!);
        if (lat != null && lon != null) {
          return _ParsedGnss(
            lat: lat,
            lon: lon,
            alt: alt,
            latStr: lat.toStringAsFixed(7),
            lonStr: lon.toStringAsFixed(7),
            altStr: alt != null ? '${alt.toStringAsFixed(2)} m' : '—',
          );
        }
      }
    }

    if (fallback != null) {
      return _ParsedGnss(
        lat: fallback.lat,
        lon: fallback.lon,
        //alt: fallback.alt,
        latStr: fallback.latStr,
        lonStr: fallback.lonStr,
        altStr: fallback.altStr,
      );
    }

    return _ParsedGnss.empty();
  }
}

class _ParsedGnss {
  final double? lat, lon, alt;
  final String? latStr, lonStr, altStr , headingStr,speedStr , timeStr;
  const _ParsedGnss({this.lat, this.lon, this.alt, this.latStr, this.lonStr, this.altStr, this.headingStr,
    this.speedStr,
    this.timeStr,});
  factory _ParsedGnss.empty() => const _ParsedGnss();
}
