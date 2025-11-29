// lib/tabs/config_tab.dart
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/char_tile_data.dart';
import '../widgets/device_header_card.dart';

class ConfigTab extends StatelessWidget {
  const ConfigTab({
    super.key,
    required this.tiles,
    required this.connected,
    required this.name,
    required this.id,
    required this.rssi,
    required this.onWriteHex,            // used for Transmission Frequency only
    required this.onReadAllSelected,     // bulk reload handler
  });

  final String name;
  final String id;
  final int? rssi;
  final bool connected;
  final List<CharTileData> tiles;

  final Future<bool> Function(CharTileData tile, List<int> bytes) onWriteHex;
  final Future<void> Function(List<CharTileData> selected) onReadAllSelected;

  static const _wanted = <String>{
    'Transmission Frequency',
    'Domain Name',
    'Server IP',
    'Server Port',
    'APN',
  };

  @override
  Widget build(BuildContext context) {
    final selected = tiles.where((t) => _wanted.contains(t.label)).toList();

    // Custom sort: "Transmission Frequency" first, then A–Z
    selected.sort((a, b) {
      const firstKey = 'Transmission Frequency';
      final aKey = a.label == firstKey;
      final bKey = b.label == firstKey;
      if (aKey && !bKey) return -1;
      if (!aKey && bKey) return 1;
      return a.label.compareTo(b.label);
    });

    if (selected.isEmpty) {
      return const Center(child: Text('No configuration values available.'));
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DeviceHeaderCard(name: name, id: id, rssi: rssi, connected: connected),
        const SizedBox(height: 12),

        Row(
          children: [
            Text(
              'Configuration',
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: connected ? () => onReadAllSelected(selected) : null,
              icon: const Icon(Icons.refresh),
              label: const Text('Reload all'),
            ),
          ],
        ),
        const SizedBox(height: 12),

        ...selected.map((t) => _ConfigRow(
          tile: t,
          connected: connected,
          onWriteHex: onWriteHex,
        )),
        const SizedBox(height: 16),
      ],
    );
  }
}

/* ----------------------- Transmission Frequency presets -------------------- */

class _Opt {
  final String label;
  final int seconds;
  const _Opt(this.label, this.seconds);
}

const List<_Opt> _kFreqOptions = <_Opt>[
  _Opt('5 min', 300),
  _Opt('10 min', 600),
  _Opt('15 min', 900),
  _Opt('20 min', 1200),
  _Opt('30 min', 1800),
  _Opt('1 Hr (24 times a day)', 3600),
  _Opt('2 Hr (12 times a day)', 7200),
  _Opt('3 Hr (8 times a day)', 10800),
  _Opt('4 Hr (6 times a day)', 14400),
  _Opt('6 Hr (4 times a day)', 21600),
  _Opt('8 Hr (3 times a day)', 28800),
  _Opt('12 Hr (2 times a day)', 43200),
  _Opt('24 Hr (Once a day)', 86400),
];

/* -------------------------------------------------------------------------- */

class _ConfigRow extends StatefulWidget {
  const _ConfigRow({
    required this.tile,
    required this.connected,
    required this.onWriteHex,
  });

  final CharTileData tile;
  final bool connected;
  final Future<bool> Function(CharTileData tile, List<int> bytes) onWriteHex;

  @override
  State<_ConfigRow> createState() => _ConfigRowState();
}

class _ConfigRowState extends State<_ConfigRow> {
  final _controller = TextEditingController();
  String _status = '';
  bool _prefilled = false;

  int? _selectedSeconds; // only used for Transmission Frequency

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _freqSecondsToMinutesDisplay(String decoded) {
    final trimmed = decoded.trim();
    if (trimmed.isEmpty) return '';
    final seconds = int.tryParse(trimmed);
    if (seconds == null) return decoded; // fallback if not numeric

    final minutes = seconds / 60.0;

    // If it's an exact integer number of minutes, no decimals
    if (minutes == minutes.roundToDouble()) {
      final mInt = minutes.toInt();
      return '$mInt min${mInt == 1 ? '' : 's'}';
    }

    // Otherwise, show one decimal
    final mStr = minutes.toStringAsFixed(1);
    return '$mStr min';
  }


  bool get _allowWrite =>
      widget.connected &&
          widget.tile.canWrite &&
          widget.tile.label == 'Transmission Frequency';

  @override
  Widget build(BuildContext context) {
    final t = widget.tile;

    final raw = t.lastValue ?? const <int>[];
    final decoded = _decodeBytesToText(raw);

    // Pre-fill read text once (raw value from device, in seconds for freq)
    if (!_prefilled && decoded.trim().isNotEmpty) {
      _controller.text = decoded.trim();
      _prefilled = true;
    }

    // Keep dropdown selection in sync if device returns a numeric value (seconds)
    final numericDeviceVal = int.tryParse(decoded.trim());
    if (_selectedSeconds == null && numericDeviceVal != null) {
      final exists = _kFreqOptions.any((o) => o.seconds == numericDeviceVal);
      if (exists) _selectedSeconds = numericDeviceVal;
    }

    final last = t.lastUpdated == null
        ? '—'
        : TimeOfDay.fromDateTime(t.lastUpdated!).format(context);

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const keyLabel = 'Transmission Frequency';
    final isFreq = t.label == keyLabel;

    // ---------- NEW: display value for "Read" block (mins for freq) ----------
    String readDisplay;
    if (isFreq) {
      final trimmed = decoded.trim();
      if (trimmed.isEmpty) {
        readDisplay = '';
      } else {
        final seconds = int.tryParse(trimmed);
        if (seconds == null) {
          // fallback if not numeric
          readDisplay = decoded;
        } else {
          final minutes = seconds / 60.0;
          if (minutes == minutes.roundToDouble()) {
            final mInt = minutes.toInt();
            readDisplay = '$mInt min${mInt == 1 ? '' : 's'}';
          } else {
            readDisplay = '${minutes.toStringAsFixed(1)} min';
          }
        }
      }
    } else {
      readDisplay = decoded;
    }
    // -------------------------------------------------------------------------

    return Card(
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                t.label,
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              subtitle: Row(
                children: [
                  _UuidChip(text: _shortUuid(t.characteristic.uuid.toString())),
                  const SizedBox(width: 8),
                  _StatusDot(connected: widget.connected),
                ],
              ),
              trailing: IconButton(
                tooltip: !widget.connected ? 'Device not connected' : 'Refresh',
                onPressed: (!widget.connected || !t.canRead) ? null : _refreshRead,
                icon: const Icon(Icons.refresh),
              ),
            ),

            // Read block
            const SizedBox(height: 4),
            Text('Read', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.surfaceVariant.withOpacity(0.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.visibility, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SelectableText(
                      readDisplay.isEmpty ? '—' : readDisplay,
                      style: theme.textTheme.bodyLarge
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: readDisplay.isEmpty ? 'Nothing to copy' : 'Copy',
                    onPressed: readDisplay.isEmpty
                        ? null
                        : () async {
                      await Clipboard.setData(
                        ClipboardData(text: readDisplay),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Copied')),
                      );
                    },
                    icon: const Icon(Icons.copy_all),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Icons.update, size: 16),
                const SizedBox(width: 6),
                Text('Last updated: $last', style: theme.textTheme.labelSmall),
              ],
            ),

            // Write block
            const SizedBox(height: 16),
            Text(
              _allowWrite ? 'Write' : 'Write (disabled)',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 8),

            if (isFreq) ...[
              // Transmission Frequency: dropdown + Apply
              DropdownButtonFormField<int>(
                value: _selectedSeconds ?? _preselectFromDecoded(_controller
                    .text),
                items: _kFreqOptions
                    .map(
                      (o) => DropdownMenuItem<int>(
                    value: o.seconds,
                    child: Text(o.label),
                  ),
                )
                    .toList(),
                onChanged:
                _allowWrite ? (v) => setState(() => _selectedSeconds = v) : null,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.schedule),
                  isDense: true,
                  contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  hintText: 'Select transmission frequency',
                  helperText: 'Writes seconds as ASCII (e.g., 3600 for 1 hour)',
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity, // 🔹 make the button wide (full row width)
                child: FilledButton.icon(
                  onPressed: _allowWrite && _selectedSeconds != null
                      ? () => _sendSelectedSeconds(_selectedSeconds!)
                      : null,
                  icon: const Icon(Icons.send),
                  label: const Text('Send'), // 🔹 changed from "Apply" to "Send"
                ),
              ),
            ] else ...[
              // Non-frequency rows keep the existing (disabled) text UI for consistency
              LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 420;

                  final field = TextField(
                    controller: _controller,
                    enabled: _allowWrite,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.edit),
                      hintText: 'Writes are disabled',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 12),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    maxLines: 1,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _allowWrite ? _sendValue() : null,
                  );

                  final sendBtn = FilledButton.icon(
                    onPressed: _allowWrite ? _sendValue : null,
                    icon: const Icon(Icons.send),
                    label: const Text('Send'),
                  );

                  if (isWide) {
                    return Row(
                      children: [
                        Expanded(child: field),
                        const SizedBox(width: 10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 120),
                          child: sendBtn,
                        ),
                      ],
                    );
                  } else {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        field,
                        const SizedBox(height: 10),
                        sendBtn,
                      ],
                    );
                  }
                },
              ),
            ],

            if (_status.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(_status, style: theme.textTheme.labelMedium),
            ],
          ],
        ),
      ),
    );
  }


  // --- actions ---
  Future<void> _refreshRead() async {
    try {
      final v = await widget.tile.characteristic.read();
      final decoded = _decodeBytesToText(v);
      setState(() {
        widget.tile.lastValue = v;
        widget.tile.lastUpdated = DateTime.now();
        _controller.text = decoded;

        final asInt = int.tryParse(decoded.trim());
        if (asInt != null && _kFreqOptions.any((o) => o.seconds == asInt)) {
          _selectedSeconds = asInt;
        }
      });
    } catch (_) {}
  }

  Future<void> _sendValue() async {
    final raw = _controller.text.trim();
    if (raw.isEmpty) {
      setState(() => _status = 'Please enter a value.');
      return;
    }
    setState(() => _status = 'Writing…');
    final ok = await widget.onWriteHex(widget.tile, utf8.encode(raw));
    setState(() => _status = ok ? 'Written ✓' : 'Failed ✕');
  }

  Future<void> _sendSelectedSeconds(int seconds) async {
    setState(() => _status = 'Writing…');
    final payload = utf8.encode(seconds.toString()); // ASCII seconds
    final ok = await widget.onWriteHex(widget.tile, payload);
    setState(() => _status = ok ? 'Written ✓' : 'Failed ✕');

    if (ok) {
      // reflect new value in the read block
      setState(() {
        widget.tile.lastValue = payload;
        widget.tile.lastUpdated = DateTime.now();
        _controller.text = seconds.toString();
      });
    }
  }

  // --- helpers ---
  int? _preselectFromDecoded(String s) {
    final n = int.tryParse(s.trim());
    if (n == null) return null;
    return _kFreqOptions.any((o) => o.seconds == n) ? n : null;
  }

  String _decodeBytesToText(List<int> bytes) {
    if (bytes.isEmpty) return '';
    final s = String.fromCharCodes(bytes).trim();
    if (s.isNotEmpty) return s;
    final n = bytes.length <= 32 ? bytes.length : 32;
    final hex = bytes
        .take(n)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join(' ');
    return bytes.length <= 32 ? hex : '$hex …(+${bytes.length - 32})';
  }

  String _shortUuid(String full, {int take = 4}) {
    final head = full.split('-').first.toLowerCase();
    return head.length >= take ? head.substring(head.length - take) : head;
  }
}

class _UuidChip extends StatelessWidget {
  const _UuidChip({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: t.colorScheme.surfaceVariant,
      ),
      child: Text(text, style: t.textTheme.labelSmall),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.connected});
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final color = connected ? Colors.green : Colors.redAccent;
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          connected ? 'Connected' : 'Disconnected',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ],
    );
  }
}
