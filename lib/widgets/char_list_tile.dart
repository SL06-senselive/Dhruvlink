// lib/widgets/char_list_tile.dart
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../models/char_tile_data.dart';

// helpers (keep lightweight here)
String shortUuid(Guid uuid) {
  final head = uuid.toString().split('-').first.toLowerCase();
  return head.length >= 4 ? head.substring(head.length - 4) : head;
}
String fmtAge(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inSeconds < 60) return '${d.inSeconds}s ago';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  return '${d.inDays}d ago';
}
String bytesToHex(List<int> b) => b.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ');
String bytesToAscii(List<int> b) => String.fromCharCodes(b.map((x) => (x >= 32 && x <= 126) ? x : 46));

class TinyChip extends StatelessWidget {
  const TinyChip({super.key, required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: theme.colorScheme.outlineVariant.withOpacity(0.7), width: 1),
        color: theme.colorScheme.surface,
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall!.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class CharListTile extends StatelessWidget {
  const CharListTile({
    super.key,
    required this.tile,
    required this.connected,
    required this.decodedText,
    this.leadingIcon,
    this.trailing,
  });

  final CharTileData tile;
  final bool connected;
  final String decodedText;
  final IconData? leadingIcon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bytes = tile.lastValue ?? const <int>[];
    final hex = bytes.isEmpty ? '—' : bytesToHex(bytes);
    final ascii = bytes.isEmpty ? '—' : bytesToAscii(bytes);
    final when = tile.lastUpdated == null ? '—' : fmtAge(tile.lastUpdated!);

    final valueText = decodedText.trim().isNotEmpty
        ? decodedText.trim()
        : (ascii.trim().isNotEmpty ? ascii.trim() : hex);

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40, height: 40, alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: theme.colorScheme.surfaceVariant,
              ),
              child: Icon(leadingIcon ?? Icons.tune, size: 22),
            ),
            const SizedBox(width: 12),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tile.label, softWrap: true,
                      style: theme.textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w600, height: 1.15)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8, runSpacing: 6,
                    children: [
                      TinyChip(text: shortUuid(tile.characteristic.uuid)),
                      if (tile.canRead) const TinyChip(text: 'READ'),
                      if (tile.canNotify) TinyChip(text: tile.isNotifying ? 'NOTIFY ON' : 'NOTIFY OFF'),
                      if (tile.canWrite) const TinyChip(text: 'WRITE'),
                      TinyChip(text: when),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(width: 12),

            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text(
                valueText,
                textAlign: TextAlign.right,
                softWrap: true,
                maxLines: 3,
                overflow: TextOverflow.fade,
                style: theme.textTheme.bodyLarge!.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                  color: theme.colorScheme.onSurface.withOpacity(0.9),
                ),
              ),
            ),

            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}
