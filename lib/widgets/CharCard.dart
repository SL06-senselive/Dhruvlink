import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../models/char_tile_data.dart';
import '../utils/ble_decoders.dart'; // decodeKnownCharacteristic

class CharCard extends StatelessWidget {
  const CharCard(this.data, {super.key, required this.connected});

  final CharTileData data;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bytes = data.lastValue ?? const <int>[];
    final decoded = decodeKnownCharacteristic(data.characteristic.uuid, bytes);
    final shown = (decoded == null || decoded.trim().isEmpty) ? '—' : decoded.trim();
    final icon = _iconFor(data.label);

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, size: 22, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  data.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ]),
            const Spacer(),
            Text(
              shown,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: connected ? theme.colorScheme.onSurface : theme.colorScheme.outline,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _shortUuid(data.characteristic.uuid),
              style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  IconData _iconFor(String label) {
    switch (label) {
      case 'Battery Voltage': return Icons.battery_full;
      case 'Power Source': return Icons.power;
      case 'Device Reset Alert': return Icons.restart_alt;
      case 'RSSI': return Icons.network_cell;
      case 'ble Alert': return Icons.bluetooth_searching;
      case '4G Alert': return Icons.signal_cellular_alt;
      case 'GNSS Data': return Icons.public;
      case 'Transmission Frequency': return Icons.schedule;
      case 'Domain Name': return Icons.language;
      case 'Server IP': return Icons.dns;
      case 'Server Port': return Icons.input;
      case 'APN': return Icons.router;
      default: return Icons.memory;
    }
  }

  String _shortUuid(Guid uuid, {int max = 8}) {
    final raw = uuid.toString();
    final head = raw.contains('-') ? raw.split('-').first : raw;
    return head.length <= max ? head : head.substring(0, max);
  }
}
