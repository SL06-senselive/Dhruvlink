// lib/utils/ble_hex_conv.dart
import 'dart:typed_data';
import 'package:collection/collection.dart';

/// Converts value using UUID-specific rules (short hex like "a011").
/// Return null if UUID is unknown; caller can try label/fallback encoders.
List<int>? encodeValueByUuid(String uuidString, String input) {
  final short = shortUuid(uuidString); // e.g., "a011"
  switch (short) {
    case 'a011':
    // Commonly used for "Transmission Frequency" in your app.
    // Accept "mm:ss", "m:ss", or integer seconds (e.g., "600").
      return _encodeTxFrequency(input.trim());

  // Add more UUID-specific mappings here:
  // case 'a012': return _ipv4(input.trim());
  // case 'a013': return _u16LE(_toInt(input.trim()));
  // case 'a014': return _ascii(input.trim());

    default:
      return null;
  }
}

/// Converts a user-entered value into bytes using the **label**.
/// If label is unknown, this returns null and caller should try fallback.
List<int>? encodeValueByLabel(String label, String input) {
  final trimmed = input.trim();

  switch (label) {
    case 'Transmission Frequency':
      return _encodeTxFrequency(trimmed);
    case 'Domain Name':
      return _ascii(trimmed);
    case 'Server IP':
      return _ipv4(trimmed);
    case 'Server Port':
      return _u16LE(_toInt(trimmed));
    case 'APN':
      return _ascii(trimmed);
    default:
      return null; // let caller run generic fallback
  }
}

/// Generic fallback encoder (try IPv4 -> u16 -> ASCII).
List<int>? encodeFallback(String input) {
  final v = input.trim();

  final ip = _ipv4(v);
  if (ip != null) return ip;

  final asInt = _toInt(v);
  if (asInt != null) {
    final u16 = _u16LE(asInt);
    if (u16 != null) return u16;
  }

  final asc = _ascii(v);
  if (asc != null && asc.isNotEmpty) return asc;

  return null;
}

/// --- Helpers below ---

// "mm:ss" / "m:ss" / "s" -> u16 seconds (LE)
List<int>? _encodeTxFrequency(String v) {
  int? totalSec;
  if (v.contains(':')) {
    final parts = v.split(':').map((e) => e.trim()).toList();
    if (parts.length != 2) return null;
    final mm = int.tryParse(parts[0]);
    final ss = int.tryParse(parts[1]);
    if (mm == null || ss == null || mm < 0 || ss < 0 || ss > 59) return null;
    totalSec = mm * 60 + ss;
  } else {
    totalSec = int.tryParse(v);
    if (totalSec == null || totalSec < 0) return null;
  }
  return _u16LE(totalSec);
}

// Dotted IPv4 string -> 4 bytes
List<int>? _ipv4(String v) {
  final parts = v.split('.');
  if (parts.length != 4) return null;
  final bytes = <int>[];
  for (final p in parts) {
    final n = int.tryParse(p);
    if (n == null || n < 0 || n > 255) return null;
    bytes.add(n);
  }
  return bytes;
}

// ASCII (no null-termination). Reject control chars except \t, \n, \r.
List<int>? _ascii(String v) {
  final codes = v.codeUnits;
  final bad = codes.firstWhereOrNull(
        (c) => (c < 32 && c != 9 && c != 10 && c != 13) || c > 0x7E,
  );
  if (bad != null) return null;
  return codes;
}

// u16 -> LE bytes
List<int>? _u16LE(int? n) {
  if (n == null || n < 0 || n > 0xFFFF) return null;
  final b = Uint8List(2);
  b[0] = n & 0xFF;
  b[1] = (n >> 8) & 0xFF;
  return b;
}

int? _toInt(String s) => int.tryParse(s);

/// Returns last 4 hex of canonical UUID (e.g., "0000a011-..." -> "a011").
String shortUuid(String uuid, {int take = 4}) {
  final head = uuid.split('-').first.toLowerCase();
  return head.length >= take ? head.substring(head.length - take) : head;
}
