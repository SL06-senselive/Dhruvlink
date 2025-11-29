// lib/tabs/diagnostics_tab.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/char_tile_data.dart';
import '../widgets/device_header_card.dart';

class DiagnosticsTab extends StatelessWidget {
  const DiagnosticsTab({
    super.key,
    required this.tiles,
    required this.connected,
    required this.name,
    required this.id,
    required this.rssi,
    required this.onReadOne,           // single read
    required this.onReadAllSelected,   // bulk read
  });

  final String name;
  final String id;
  final int? rssi;
  final bool connected;
  final List<CharTileData> tiles;

  final Future<void> Function(CharTileData) onReadOne;
  final Future<void> Function(List<CharTileData>) onReadAllSelected;

  static const _wanted = <String>{
    'Battery Voltage',
    'Power Source',
    'Device Reset Alert', // shown as "Modem Reset Count"
    'RSSI',
    'ble Alert',          // shown as "SAT Mode"
    '4G Alert',           // shown as "GSM Mode"
  };

  @override
  Widget build(BuildContext context) {
    final selected = tiles.where((t) => _wanted.contains(t.label)).toList()
      ..sort((a, b) => _displayName(a.label).compareTo(_displayName(b.label)));

    if (selected.isEmpty) {
      return const Center(child: Text('No diagnostics available.'));
    }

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

        Row(
          children: [
            Text('Diagnostics',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const Spacer(),
            Tooltip(
              message: connected ? 'Reload all' : 'Device not connected',
              child: FilledButton.icon(
                onPressed: connected ? () => onReadAllSelected(selected) : null,
                icon: const Icon(Icons.refresh),
                label: const Text('Reload all'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: selected.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (_, i) {
            final t = selected[i];
            final ui = _decodeForUi(t.label, t.lastValue ?? const []);
            final title = _displayName(t.label);

            return Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(title,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700)),
                        const Spacer(),
                        IconButton(
                          tooltip: (!connected || !t.canRead)
                              ? (!connected ? 'Device not connected' : 'Not readable')
                              : 'Refresh',
                          onPressed: (!connected || !t.canRead)
                              ? null
                              : () => onReadOne(t),
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    _ValuePresentation(ui: ui),

                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.update, size: 16),
                        const SizedBox(width: 6),
                        Text(
                          'Last updated: ${t.lastUpdated == null ? '—' : TimeOfDay.fromDateTime(t.lastUpdated!).format(context)}',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                        const Spacer(),
                        IconButton.filledTonal(
                          tooltip: ui.copyText.isEmpty ? 'Nothing to copy' : 'Copy',
                          onPressed: ui.copyText.isEmpty
                              ? null
                              : () async {
                            await Clipboard.setData(ClipboardData(text: ui.copyText));
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Copied')),
                            );
                          },
                          icon: const Icon(Icons.copy_all, size: 18),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  /// Rename labels for display
  String _displayName(String raw) {
    switch (raw) {
      case 'ble Alert':
        return 'SAT Mode';            // was "SAT Alert"
      case '4G Alert':
        return 'GSM Mode';            // was "4G Alert"
      case 'Device Reset Alert':
        return 'Modem Reset Count';
      default:
        return raw;
    }
  }

  /// Turn raw bytes into a UI-friendly structure per item.
  _UiValue _decodeForUi(String label, List<int> bytes) {
    String _ascii(List<int> b) {
      if (b.isEmpty) return '';
      final s = String.fromCharCodes(b).trim();
      final hasCtrl = s.runes.any((r) => r < 32 && r != 9 && r != 10 && r != 13);
      return hasCtrl ? '' : s;
    }

    String _hex(List<int> b, {int max = 32}) {
      if (b.isEmpty) return '';
      final n = b.length <= max ? b.length : max;
      final s = b.take(n).map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ');
      return b.length <= max ? s : '$s …(+${b.length - max})';
    }

    String _onOffFromFirstByte(List<int> b) {
      if (b.isEmpty) return 'OFF';
      final v = b.first;
      if (v == 1 || v == 0x01 || v == 0x31 /* '1' */) return 'ON';
      return 'OFF';
    }

    int? _parseAsciiInt(List<int> b) {
      final s = _ascii(b);
      if (s.isEmpty) return null;
      return int.tryParse(s);
    }

    int? _int8(List<int> b) {
      if (b.isEmpty) return null;
      final v = b.first;
      return v >= 128 ? v - 256 : v;
    }

    int? _leInt(List<int> b) {
      if (b.isEmpty) return null;
      if (b.length == 1) return b[0];
      if (b.length == 2) return b[0] | (b[1] << 8);
      if (b.length == 4) {
        return b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24);
      }
      return null;
    }

    switch (label) {
      case 'Battery Voltage': {
        final asStr = _ascii(bytes);
        if (asStr.isNotEmpty) {
          final n = int.tryParse(asStr);
          if (n != null) {
            // n is in millivolts (e.g. 3700) -> show as volts (3.7 V)
            final volts = n / 1000.0;
            final s = volts.toStringAsFixed(1); // 3.7
            return _UiValue.big('$s V', copyText: '$s V');
          }
          return _UiValue.big(asStr, copyText: asStr);
        }

        final n = _leInt(bytes);
        if (n != null) {
          final volts = n / 1000.0;
          final s = volts.toStringAsFixed(1);
          return _UiValue.big('$s V', copyText: '$s V');
        }
        return _UiValue.code(_hex(bytes));
      }


      case 'Power Source': {
        final s = _ascii(bytes);
        if (s.isNotEmpty) {
          return _UiValue.tag(s.toUpperCase(), color: Colors.blue, copyText: s.toUpperCase());
        }
        return _UiValue.code(_hex(bytes));
      }

      case 'Device Reset Alert': {
        final nAscii = _parseAsciiInt(bytes);
        if (nAscii != null) return _UiValue.big('$nAscii', copyText: '$nAscii');
        final n = _leInt(bytes);
        if (n != null) return _UiValue.big('$n', copyText: '$n');
        return _UiValue.code(_hex(bytes));
      }

      case 'RSSI': {
        final s = _ascii(bytes);
        final nAscii = s.isNotEmpty ? int.tryParse(s) : null;
        if (nAscii != null) {
          return _UiValue.big('$nAscii', copyText: '$nAscii');
        }
        final n = _int8(bytes);
        if (n != null) {
          return _UiValue.big('$n', copyText: '$n');
        }
        return _UiValue.code(_hex(bytes));
      }


      case 'ble Alert': // shown as SAT Mode
      case '4G Alert': { // shown as GSM Mode
        final onOff = _onOffFromFirstByte(bytes);
        final isOn = onOff == 'ON';
        return _UiValue.onOff(on: isOn);
      }

      default:
        final s = _ascii(bytes);
        return s.isNotEmpty ? _UiValue.big(s, copyText: s) : _UiValue.code(_hex(bytes));
    }
  }
}

class _UiValue {
  final String? bigText;
  final String? secondary;
  final String copyText;
  final bool? on;
  final Color? tagColor;
  final String? codeText;

  const _UiValue({
    this.bigText,
    this.secondary,
    this.copyText = '',
    this.on,
    this.tagColor,
    this.codeText,
  });

  factory _UiValue.big(String text, {String copyText = ''}) =>
      _UiValue(bigText: text, copyText: copyText.isEmpty ? text : copyText);

  factory _UiValue.code(String hex) => _UiValue(codeText: hex, copyText: hex);

  factory _UiValue.onOff({required bool on}) =>
      _UiValue(on: on, copyText: on ? 'ON' : 'OFF');

  factory _UiValue.tag(String text, {Color? color, String? copyText}) =>
      _UiValue(bigText: text, tagColor: color, copyText: copyText ?? text);
}

class _ValuePresentation extends StatelessWidget {
  const _ValuePresentation({super.key, required this.ui});
  final _UiValue ui;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;

    if (ui.on != null) {
      final on = ui.on!;
      final bg = (on ? Colors.green : Colors.redAccent).withOpacity(0.12);
      final fg = on ? Colors.green[800] : Colors.redAccent[700];
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: on ? Colors.green : Colors.redAccent),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(on ? Icons.power : Icons.power_off, size: 18, color: fg),
            const SizedBox(width: 8),
            Text(on ? 'ON' : 'OFF',
                style: t.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: fg,
                )),
          ],
        ),
      );
    }

    if (ui.bigText != null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceVariant.withOpacity(0.55),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                ui.bigText!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            if (ui.tagColor != null) ...[
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: ui.tagColor!.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  ui.bigText!,
                  style: t.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: ui.tagColor!.withOpacity(0.9),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceVariant.withOpacity(0.4),
        borderRadius: BorderRadius.circular(12),
      ),
      child: SelectableText(
        ui.codeText ?? '—',
        style: const TextStyle(fontFamily: 'monospace'),
      ),
    );
  }
}
