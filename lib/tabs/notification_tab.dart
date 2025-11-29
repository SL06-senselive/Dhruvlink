// lib/tabs/notification_tab.dart
import 'dart:async';
import 'package:flutter/material.dart';
import '../models/char_tile_data.dart';
import '../utils/ble_decoders.dart' show GnssReading, parseGnssLlaTime;

class NotificationTab extends StatefulWidget {
  const NotificationTab({
    super.key,
    required this.tiles,
    required this.connected,
    required this.onNotifyStream,          // stream of CharTileData updates
    this.watchUuids = const <String>{},    // UUIDs (lowercase) to highlight/announce
    this.showSnackOnWatched = true,        // optional snack on watched UUIDs
  });

  final List<CharTileData> tiles;
  final bool connected;
  final Stream<CharTileData> onNotifyStream;
  final Set<String> watchUuids;
  final bool showSnackOnWatched;

  @override
  State<NotificationTab> createState() => _NotificationTabState();
}

class _NotificationTabState extends State<NotificationTab> {
  late final ScrollController _scroll;
  StreamSubscription<CharTileData>? _sub;

  // UUID(lowercase) -> flash-until time
  final Map<String, DateTime> _flashUntil = {};
  static const _flashMs = 1200;

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController();

    _sub = widget.onNotifyStream.listen((tile) {
      final charUuidLower = tile.characteristic.uuid.toString().toLowerCase();
      _flashUntil[charUuidLower] =
          DateTime.now().add(const Duration(milliseconds: _flashMs));

      // ---- NEW: snack for ANY notify ----
      final serviceShort = _shortUuid(_tryServiceUuidString(tile) ?? '');
      final charShort = _shortUuid(tile.characteristic.uuid.toString());

      // If it decodes as GNSS (A031 format), show coordinates; else generic message.
      final bytes = tile.lastValue ?? const <int>[];
      final gnss = parseGnssLlaTime(bytes);
      final msg = (gnss != null)
          ? 'Coordinates updated to {${gnss.lat.toStringAsFixed(6)}, ${gnss.lon.toStringAsFixed(6)}} for $charShort characteristic of $serviceShort service.'
          : 'Value updated for $charShort characteristic of $serviceShort service.';

      if (mounted) {
        // keep it lightweight; no stacking wall of snacks
        final m = ScaffoldMessenger.of(context);
        m.removeCurrentSnackBar();
        m.showSnackBar(
          SnackBar(
            content: Text(msg),
            duration: const Duration(milliseconds: 1400),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      // -----------------------------------

      // For watched UUIDs, optional announce + scroll
      if (widget.watchUuids.contains(charUuidLower)) {
        if (widget.showSnackOnWatched && mounted) {
          final m = ScaffoldMessenger.of(context);
          m.showSnackBar(
            const SnackBar(
              content: Text('New data from watched characteristic'),
              duration: Duration(milliseconds: 1000),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final idx = _notifyingTiles.indexWhere(
                (t) => t.characteristic.uuid.toString().toLowerCase() == charUuidLower,
          );
          if (idx >= 0 && _scroll.hasClients) {
            _scroll.animateTo(
              (idx * 92.0).clamp(0, _scroll.position.maxScrollExtent),
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
            );
          }
        });
      }

      if (mounted) setState(() {}); // repaint to show new payload & flash
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  // ---- helpers ----

  // Safely get the service UUID string if available.
  String? _tryServiceUuidString(CharTileData t) {
    try {
      final svc = t.characteristic.serviceUuid; // FlutterBluePlus exposes this
      return svc.toString();
    } catch (_) {
      return null;
    }
  }

  // Return last 4 hex chars of a UUID string (lowercased).
  String _shortUuid(String uuidStr) {
    if (uuidStr.isEmpty) return 'unknown';
    final head = uuidStr.split('-').first.toLowerCase();
    return head.length >= 4 ? head.substring(head.length - 4) : head;
  }

  String _hex(List<int> b, {int max = 64}) {
    final n = b.length <= max ? b.length : max;
    final s =
    b.take(n).map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ');
    return b.length <= max ? s : '$s …(+${b.length - max})';
  }

  List<CharTileData> get _notifyingTiles {
    final list = widget.tiles.where((t) => t.canNotify).toList()
      ..sort((a, b) => a.label.compareTo(b.label));
    return list;
  }

  bool _isFlashing(String uuid) {
    final until = _flashUntil[uuid.toLowerCase()];
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _flashUntil.remove(uuid.toLowerCase());
    return false;
  }

  // ---- UI ----

  @override
  Widget build(BuildContext context) {
    final notifyingTiles = _notifyingTiles;

    if (notifyingTiles.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            widget.connected
                ? 'No characteristics with notify/indicate found.'
                : 'Device not connected.',
            style: Theme.of(context).textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.all(12),
      itemCount: notifyingTiles.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final t = notifyingTiles[i];
        final uuid = t.characteristic.uuid.toString();
        final ts = t.lastUpdated != null
            ? TimeOfDay.fromDateTime(t.lastUpdated!).format(context)
            : '—';
        final payload = (t.lastValue != null && t.lastValue!.isNotEmpty)
            ? _hex(t.lastValue!)
            : '—';

        final watched = widget.watchUuids.contains(uuid.toLowerCase());
        final flashing = _isFlashing(uuid);

        return AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: flashing
                ? (watched
                ? Colors.amber.withOpacity(0.18)
                : Colors.green.withOpacity(0.12))
                : Colors.transparent,
          ),
          child: Card(
            elevation: 1.5,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            child: ListTile(
              contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              title: Row(
                children: [
                  Icon(t.isNotifying
                      ? Icons.notifications_active
                      : Icons.notifications_none),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t.label,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: t.isNotifying
                          ? Colors.green.withOpacity(0.15)
                          : Colors.grey.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      t.isNotifying ? 'NOTIFY ON' : 'NOTIFY OFF',
                      style: TextStyle(
                        fontSize: 11,
                        color: t.isNotifying
                            ? Colors.green
                            : Colors.grey[700],
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('UUID: $uuid${watched ? '  (watched)' : ''}'),
                    const SizedBox(height: 6),
                    Text('Last @ $ts'),
                    const SizedBox(height: 6),
                    SelectableText(
                      'Payload (hex): $payload',
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
