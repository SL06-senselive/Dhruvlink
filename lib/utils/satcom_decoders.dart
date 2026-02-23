import 'satcom_location.dart';

SatcomLocation decodeSatcomLocation(List<int> payload) {
  if (payload.length != 14) {
    throw ArgumentError('Expected 14-byte SatCom location payload');
  }

  // ---- Latitude (3 bytes, signed magnitude, milli-minutes) ----
  final latRaw = (payload[0] << 16) | (payload[1] << 8) | payload[2];
  final latSign = (latRaw >> 23) & 0x01;
  final latMm = latRaw & 0x7FFFFF;
  double lat = latMm / 60000.0;
  if (latSign == 1) lat = -lat;

  // ---- Longitude (4 bytes, signed magnitude, milli-minutes) ----
  final lonRaw = (payload[3] << 24) |
  (payload[4] << 16) |
  (payload[5] << 8) |
  payload[6];
  final lonSign = (lonRaw >> 24) & 0x01;
  final lonMm = lonRaw & 0xFFFFFF;
  double lon = lonMm / 60000.0;
  if (lonSign == 1) lon = -lon;

  // ---- Heading (0.1 degrees) ----
  final headingRaw = (payload[7] << 8) | payload[8];
  final headingDeg = headingRaw / 10.0;

  // ---- Speed (0.1 knots) ----
  final speedKnots = payload[9] / 10.0;

  // ---- Timestamp (Unix UTC seconds) ----
  final ts = (payload[10] << 24) |
  (payload[11] << 16) |
  (payload[12] << 8) |
  payload[13];

  return SatcomLocation(
    latitude: lat,
    longitude: lon,
    headingDeg: headingDeg,
    speedKnots: speedKnots,
    timestampUtc: DateTime.fromMillisecondsSinceEpoch(
      ts * 1000,
      isUtc: true,
    ),
  );
}
