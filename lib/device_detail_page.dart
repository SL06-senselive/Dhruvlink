// lib/device_detail_page.dart
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'device_session_page.dart';

class DeviceDetailPage extends StatelessWidget {
  final ScanResult result;

  const DeviceDetailPage({super.key, required this.result});

  @override
  Widget build(BuildContext context) {
    final device = result.device;
    final adv = result.advertisementData;

    return Scaffold(
      appBar: AppBar(
        title: const Text('ble Device Details'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _DeviceInfoCard(
            name: adv.advName.isNotEmpty
                ? adv.advName
                : (device.platformName.isNotEmpty ? device.platformName : 'Unknown'),
            id: device.remoteId.str,
            rssi: result.rssi,
            status: 'Not Connected',
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            icon: const Icon(Icons.bluetooth_connected),
            label: const Text('Open Session'),
            onPressed: () {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => BleSessionPage(
                  device: device,
                  initialName: adv.advName.isNotEmpty
                      ? adv.advName
                      : (device.platformName.isNotEmpty ? device.platformName : 'Unknown'),
                  initialRssi: result.rssi,
                ),
              ));
            },
          ),
        ],
      ),
    );
  }
}

class _DeviceInfoCard extends StatelessWidget {
  final String name;
  final String id;
  final int? rssi;
  final String status;

  const _DeviceInfoCard({
    required this.name,
    required this.id,
    required this.status,
    this.rssi,
  });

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
            child: const Icon(Icons.device_unknown, size: 28),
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
                    style: theme.textTheme.titleMedium!
                        .copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    id,
                    style: theme.textTheme.bodySmall!.copyWith(letterSpacing: 0.5),
                  ),
                  const SizedBox(height: 4),
                  if (rssi != null)
                    Text('RSSI : $rssi dBm', style: theme.textTheme.labelMedium),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: theme.colorScheme.primary.withOpacity(0.12),
            ),
            child: Text(
              status,
              style: theme.textTheme.labelMedium!.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
