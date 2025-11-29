import 'dart:async';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class CharTileData {
  CharTileData({
    required this.characteristic,
    required this.label,
    required this.canRead,
    required this.canNotify,
    this.canWrite = false,
  });

  final BluetoothCharacteristic characteristic;
  final String label;
  final bool canRead;
  final bool canNotify;
  final bool canWrite;

  List<int>? lastValue;
  DateTime? lastUpdated;
  bool isNotifying = false;
  StreamSubscription<List<int>>? sub;
}
