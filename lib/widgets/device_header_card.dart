import 'package:flutter/material.dart';

class DeviceHeaderCard extends StatelessWidget {
  const DeviceHeaderCard({
    super.key,
    required this.name,
    required this.id,
    required this.connected,
    this.rssi,
  });

  final String name;
  final String id;
  final int? rssi;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceVariant.withOpacity(0.6),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.memory, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: DefaultTextStyle(
              style: theme.textTheme.bodyMedium!,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: theme.textTheme.titleMedium!.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    id,
                    style: theme.textTheme.bodySmall!.copyWith(
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (rssi != null)
                    Text(
                      'RSSI: $rssi dBm',
                      style: theme.textTheme.labelMedium,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: connected
                  ? Colors.green.withOpacity(0.14)
                  : Colors.red.withOpacity(0.14),
            ),
            child: Text(
              connected ? 'Connected' : 'Disconnected',
              style: theme.textTheme.labelMedium!.copyWith(
                color: connected ? Colors.green : Colors.red,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
