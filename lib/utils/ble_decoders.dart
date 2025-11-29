// lib/ble_decoders.dart
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// Cache for normalized UUIDs to avoid repeated string ops
final _uuidCache = <Guid, String>{};

/// Lookup table for characteristic decoders (16-bit UUID suffix → decoder)
final _decoderMap = <String, String? Function(List<int>)>{
  // Device Information Service (0x180A)
  '2a00': _utf8,  // Device Name
  '2a29': _utf8,  // Manufacturer Name String
  '2a24': _utf8,  // Model Number String
  '2a25': _utf8,  // Serial Number String
  '2a26': _utf8,  // Firmware Revision String
  '2a27': _utf8,  // Hardware Revision String
  '2a28': _utf8,  // Software Revision String

  // Generic Access Service (0x1800)
  '2a01': _appearanceVerbose, // Appearance (u16)

  // Alert Notification Service (0x1811)
  '2a06': _alertLevel, // Alert Level (u8)

  // Battery Service (0x180F)
  '2a19': _batteryLevel, // Battery Level (u8 %)

  // Current Time Service (0x1805)
  '2a2b': _currentTime,   // Current Time (Exact Time 256)
  '2a0e': _timeZone,      // Time Zone
  '2a0f': _localTimeInfo, // Local Time Information

  // ===== Custom Diagnostics Service (0xA002) =====
  'a021': _diagBattery,       // Battery Voltage (%) from mV or direct %
  'a022': _diagPowerSource,   // Power Source (u8)
  'a023': _diagResetAlert,    // Device Reset Alert
  'a024': _diagRssi,          // RSSI (s8)
  'a025': _diagBleAlert,      // BLE Alert (u8/bitfield)
  'a026': _diag4gAlertBool,   // 4G Alert (2 bytes [sat, lte])

  // ===== Data Service (0xA003) =====
  'a011': _txFreqSeconds,     // Transmission Frequency (u16, seconds LE)
  'a012': _utf8,              // Domain Name (utf-8)
  'a013': _serverIpv4,        // Server IP (IPv4, 4 bytes)
  'a014': _serverPort,        // Server Port (u16 LE)
  'a015': _utf8,              // APN (utf-8)

  'a031': _gnssPretty,        // GNSS LLA (robust decoder)
};

/// Public API: try to decode a characteristic value.
/// Returns a friendly string, or null if unknown.
String? decodeKnownCharacteristic(Guid uuid, List<int> bytes) {
  if (bytes.isEmpty) return null;
  final id = _norm(uuid);
  final suffix = id.length >= 4 ? id.substring(id.length - 4) : id;
  final decoder = _decoderMap[suffix];
  if (decoder != null) return decoder(bytes);
  return _genericGuess(bytes); // Fallback for unknown chars
}

// ================== Standard Decoders ==================

String _utf8(List<int> b) => utf8.decode(b, allowMalformed: true).trim();

String _batteryLevel(List<int> b) => 'Battery: ${b.first}%';

String _alertLevel(List<int> b) {
  switch (b.first) {
    case 0: return 'Alert: None';
    case 1: return 'Alert: Mild';
    case 2: return 'Alert: High';
    default: return 'Alert: ${b.first}';
  }
}

String _appearanceVerbose(List<int> b) {
  if (b.length < 2) return '';
  final v = b[0] | (b[1] << 8); // u16, LE
  const map = {
    0x0000: 'Unknown',
    0x0040: 'Generic Phone',
    0x0080: 'Generic Computer',
    0x00c0: 'Generic Watch',
    0x00c1: 'Watch: Sports',
    0x0100: 'Generic Clock',
    0x0180: 'Generic Heart Rate Sensor',
    0x01c0: 'Heart Rate Sensor: Belt',
    0x02c0: 'Generic Thermometer',
    0x0340: 'Generic Glucose Meter',
    0x03c0: 'Generic Pulse Oximeter',
    0x0400: 'Generic Weight Scale',
    0x07c0: 'Generic Outdoor Sports Activity',
  };
  final name = map[v];
  return name != null
      ? 'Appearance: $name (0x${v.toRadixString(16).padLeft(4, '0')})'
      : 'Appearance: 0x${v.toRadixString(16).padLeft(4, '0')} ($v)';
}

String _currentTime(List<int> b) {
  if (b.length < 7) return '';
  final year = b[0] | (b[1] << 8);
  final month = b[2];
  final day = b[3];
  final h = b[4];
  final m = b[5];
  final s = b[6];
  return _formatDateTime(year, month, day, h, m, s);
}

String _timeZone(List<int> b) {
  if (b.isEmpty) return '';
  final tz = b[0] >= 128 ? b[0] - 256 : b[0]; // s8
  return _formatTimeZone(tz);
}

String _localTimeInfo(List<int> b) {
  if (b.isEmpty) return '';
  final tzText = _timeZone(b);
  String dstText = 'DST: Unknown';
  if (b.length >= 2) {
    final dst = b[1];
    if (dst != 0xFF) {
      dstText = _formatTimeZone(dst, prefix: 'DST');
    }
  }
  return '$tzText, $dstText';
}

// ================== Custom Diagnostics Decoders ==================

String _diagResetAlert(List<int> b) =>
    b.isEmpty ? 'Reset Alert: invalid' : '${b[0]}';

String _diagRssi(List<int> b) {
  if (b.isEmpty) return 'RSSI: invalid';
  final rssi = b[0].toSigned(8);
  return '$rssi dBm';
}

String _diagBleAlert(List<int> b) {
  if (b.isEmpty) return 'ble Alert: none';
  // Treat non-zero as ON when 1 byte; otherwise show hex/bit summary
  if (b.length == 1) return b[0] != 0 ? 'ON' : 'OFF';
  final hex = _bytesToHex(b);
  final bits = <int>[];
  for (int i = 0; i < 8; i++) {
    if (((b[0] >> i) & 1) == 1) bits.add(i);
  }
  return bits.isEmpty ? hex : '$hex (bits: ${bits.join(",")})';
}

String _diag4gAlertBool(List<int> b) {
  // Expect 2 bytes: [satellite, lte]. Treat any non-zero as ON.
  final sat = b.isNotEmpty && b[0] != 0;
  final lte = b.length >= 2 && b[1] != 0;
  return '${lte ? "ON" : "OFF"}';
}

String _txFreqSeconds(List<int> b) {
  if (b.length < 2) return 'Tx Interval: invalid';
  final sec = (b[0] & 0xFF) | ((b[1] & 0xFF) << 8); // u16 LE
  return '${sec} s';
}

String _serverIpv4(List<int> b) {
  if (b.length < 4) return 'Server IP: invalid';
  return '${b[0]}.${b[1]}.${b[2]}.${b[3]}';
}

String _serverPort(List<int> b) {
  if (b.length < 2) return '0000';
  final port = b[0] | (b[1] << 8); // u16 LE
  return '$port';
}

// Battery %
// - If 1 byte: treat as percent 0..100
// - If 2+ bytes: treat first 2 as millivolts (u16 LE) and map to %
String _diagBattery(List<int> b) {
  if (b.isEmpty) return 'Battery: invalid';
  if (b.length == 1) return '${b[0].clamp(0, 100)}%';
  final mv = (b[0] & 0xFF) | ((b[1] & 0xFF) << 8);
  final pct = _liIonPercentFromMv(mv);
  return '$pct%';
}

int _liIonPercentFromMv(int mv) {
  if (mv <= 3300) return 0;
  if (mv >= 4200) return 100;
  const points = <int, int>{
    3300: 0, 3500: 5, 3650: 10, 3700: 20, 3750: 30, 3800: 40, 3850: 50,
    3900: 60, 3950: 70, 4000: 80, 4050: 85, 4100: 90, 4150: 95, 4200: 100,
  };
  final keys = points.keys.toList()..sort();
  int lower = keys.first, upper = keys.last;
  for (final k in keys) {
    if (k <= mv) lower = k;
    if (k >= mv) { upper = k; break; }
  }
  final lp = points[lower]!, up = points[upper]!;
  if (lower == upper) return lp;
  final t = (mv - lower) / (upper - lower);
  return (lp + (up - lp) * t).round().clamp(0, 100);
}

// ================== GNSS ==================

class GnssReading {
  final double lat;           // degrees
  final double lon;           // degrees
  final double altMeters;     // meters
  final DateTime? timeUtc;    // optional

  const GnssReading(this.lat, this.lon, this.altMeters, {this.timeUtc});

  String get latStr => lat.toStringAsFixed(6);
  String get lonStr => lon.toStringAsFixed(6);
  String get altStr => '${altMeters.toStringAsFixed(2)} m';
  String get timeStr => timeUtc == null ? '—' : timeUtc!.toIso8601String();
}

/// Robust decoder for a031. Tries (in order):
/// 1) **BE 14B**: i32 latE7, i32 lonE7, i16 alt_m, u32 unix_time   (e.g., 11 0E 22 78 2E 05 28 90 00 D8 68 BD B3 08)
/// 2) **LE 12B**: i32 latE7, i32 lonE7, i32 alt_cm
/// 3) **BE 16B**: i32 latE7, i32 lonE7, i32 alt_cm, u32 unix_time
GnssReading? parseGnssLlaTime(List<int> bytes) {
  if (bytes.isEmpty) return null;
  final u = Uint8List.fromList(bytes);

  int i32BE(int o) => (u[o] << 24) | (u[o + 1] << 16) | (u[o + 2] << 8) | u[o + 3];
  int i32LE(int o) => (u[o]) | (u[o + 1] << 8) | (u[o + 2] << 16) | (u[o + 3] << 24);
  int i16BE(int o) {
    int v = (u[o] << 8) | u[o + 1];
    if (v & 0x8000 != 0) v -= 0x10000;
    return v;
  }

  bool ok(double lat, double lon) => lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180;

  // (1) 14-byte BE layout: lat(4) lon(4) alt_m(2) time(4)
  if (u.length >= 14) {
    final lat = i32BE(0) / 1e7;
    final lon = i32BE(4) / 1e7;
    final alt = i16BE(8) * 1.0; // meters
    final ts  = i32BE(10) >>> 0;
    if (ok(lat, lon)) {
      return GnssReading(lat, lon, alt,
          timeUtc: DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true));
    }
  }

  // (2) 12-byte LE layout: lat(4) lon(4) alt_cm(4)
  if (u.length >= 12) {
    final lat = i32LE(0) / 1e7;
    final lon = i32LE(4) / 1e7;
    final alt = i32LE(8) / 100.0; // cm -> m
    if (ok(lat, lon)) {
      return GnssReading(lat, lon, alt);
    }
  }

  // (3) 16-byte BE layout: lat(4) lon(4) alt_cm(4) time(4)
  if (u.length >= 16) {
    final lat = i32BE(0) / 1e7;
    final lon = i32BE(4) / 1e7;
    final alt = i32BE(8) / 100.0; // cm -> m
    final ts  = i32BE(12) >>> 0;
    if (ok(lat, lon)) {
      return GnssReading(lat, lon, alt,
          timeUtc: DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true));
    }
  }

  return null; // unknown/unsupported payload
}

String? _gnssPretty(List<int> b) {
  final r = parseGnssLlaTime(b);
  if (r == null) return null;
  final t = r.timeUtc == null ? '' : ' @ ${r.timeStr}';
  return 'Lon ${r.lonStr}, Lat ${r.latStr}, Alt ${r.altStr}$t';
}

// ================== Helpers ==================

String _norm(Guid uuid) => _uuidCache.putIfAbsent(
  uuid,
      () => uuid.toString().toLowerCase().replaceAll('-', ''),
);

String? _genericGuess(List<int> b) {
  if (_looksUtf8(b)) return _utf8(b);
  if (b.length == 1) return 'u8: ${b[0]}';
  if (b.length == 2) return 'u16(le): ${b[0] | (b[1] << 8)}';
  if (b.length == 4) {
    return 'u32(le): ${b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24)}';
  }
  return null;
}

bool _looksUtf8(List<int> b) {
  if (b.isEmpty) return false;
  final printable = b.where((x) => x >= 32 && x <= 126).length;
  return printable >= (b.length * 0.6);
}

String _formatDateTime(int year, int month, int day, int h, int m, int s) {
  String two(int x) => x.toString().padLeft(2, '0');
  return 'Time: $year-${two(month)}-${two(day)} ${two(h)}:${two(m)}:${two(s)}';
}

String _formatTimeZone(int value, {String prefix = 'Time Zone'}) {
  final minutes = value * 15;
  final sign = minutes >= 0 ? '+' : '-';
  final absMin = minutes.abs();
  final hh = (absMin ~/ 60).toString().padLeft(2, '0');
  final mm = (absMin % 60).toString().padLeft(2, '0');
  return '$prefix: UTC$sign$hh:$mm';
}

double? float32le(List<int> b) {
  if (b.length < 4) return null;
  final bd = ByteData.sublistView(Uint8List.fromList(b));
  return bd.getFloat32(0, Endian.little);
}

double? sfloat11073(List<int> b) {
  if (b.length < 2) return null;
  final raw = b[0] | (b[1] << 8);
  int mantissa = raw & 0x0FFF;
  if (mantissa >= 0x0800) mantissa -= 0x1000; // sign
  int exp = (raw >> 12) & 0x0F;
  if (exp >= 0x8) exp -= 0x10; // sign
  return mantissa * _pow10(exp);
}

double? float11073(List<int> b) {
  if (b.length < 4) return null;
  int mantissa = (b[0] | (b[1] << 8) | (b[2] << 16)) & 0x00FFFFFF;
  if (mantissa >= 0x800000) mantissa -= 0x1000000;
  int exp = b[3];
  if (exp >= 0x80) exp -= 0x100;
  return mantissa * _pow10(exp);
}

double _pow10(int e) {
  const table = <int, double>{
    -8: 1e-8, -7: 1e-7, -6: 1e-6, -5: 1e-5, -4: 1e-4, -3: 1e-3,
    -2: 1e-2, -1: 1e-1, 0: 1, 1: 10, 2: 100, 3: 1e3, 4: 1e4,
    5: 1e5, 6: 1e6, 7: 1e7, 8: 1e8,
  };
  return table[e] ?? math.pow(10, e).toDouble();
}

String _bytesToHex(List<int> b) =>
    b.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ');

String _diagPowerSource(List<int> b) {
  if (b.isEmpty) return 'invalid';
  switch (b[0]) {
    case 0: return 'Battery';
    case 1: return 'USB';
    case 2: return 'DC Supply';
    default: return '${b[0]}';
  }
}