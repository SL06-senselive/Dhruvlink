class SatcomLocation {
  final double latitude;
  final double longitude;
  final double headingDeg;
  final double speedKnots;
  final DateTime timestampUtc;

  const SatcomLocation({
    required this.latitude,
    required this.longitude,
    required this.headingDeg,
    required this.speedKnots,
    required this.timestampUtc,
  });
}
