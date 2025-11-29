// lib/main.dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'device_detail_page.dart';

void main() => runApp(const MaterialApp(home: BleDevicesPage()));

class BleDevicesPage extends StatefulWidget {
  const BleDevicesPage({super.key});
  @override
  State<BleDevicesPage> createState() => _BleDevicesPageState();
}

class _BleDevicesPageState extends State<BleDevicesPage> {
  // === Filters ===
  static const String _kDhruvantPrefix = 'Dhruvant_';
  // If your devices advertise a custom service UUID, fill it and
  // optionally use withServices at startScan for rock-solid filtering.
  // static const Guid _kDhruvantService =
  //     Guid('0000xxxx-0000-1000-8000-00805f9b34fb');

  final Map<DeviceIdentifier, ScanResult> _results = {};
  bool _scanning = false;

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<bool>? _isScanningSub;
  StreamSubscription<BluetoothAdapterState>? _adapterStateSub;
  BluetoothAdapterState _adapterState = BluetoothAdapterState.unknown;

  // Throttle UI rebuilds during scan bursts
  Timer? _throttle;

  @override
  void initState() {
    super.initState();
    _requestInitialPerms();

    _isScanningSub = FlutterBluePlus.isScanning.listen((v) {
      if (mounted) setState(() => _scanning = v);
    });

    _adapterStateSub = FlutterBluePlus.adapterState.listen((s) {
      if (mounted) setState(() => _adapterState = s);
    });
  }

  @override
  void dispose() {
    _stopScan();
    _isScanningSub?.cancel();
    _adapterStateSub?.cancel();
    _throttle?.cancel();
    super.dispose();
  }

  // ===== Permissions & Preconditions =====

  Future<void> _requestInitialPerms() async {
    final statuses = await [
      Permission.locationWhenInUse, // needed on Android 11; harmless on 12+
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
    ].request();

    if (!mounted) return;

    final denied = statuses.values.any(
          (s) => s.isDenied || s.isPermanentlyDenied || s.isRestricted,
    );

    if (denied) {
      _showSnack(
        'Bluetooth & Location permissions are required.',
        action: SnackBarAction(label: 'Settings', onPressed: openAppSettings),
      );
    }
  }

  Future<bool> _isLocationServiceEnabled() async {
    final status = await Permission.location.serviceStatus;
    return status == ServiceStatus.enabled;
  }

  Future<bool> _ensureReadyToScan() async {
    // (1) Runtime permissions
    final haveLoc = await Permission.locationWhenInUse.isGranted;
    final haveScan = await Permission.bluetoothScan.isGranted;
    final haveConn = await Permission.bluetoothConnect.isGranted;

    if (!haveLoc || !haveScan || !haveConn) {
      final req = await [
        Permission.locationWhenInUse,
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
      ].request();

      final denied = req.values.any(
            (s) => s.isDenied || s.isPermanentlyDenied || s.isRestricted,
      );
      if (denied) {
        _showSnack(
          'Permissions denied. Open Settings to grant.',
          action: SnackBarAction(label: 'Settings', onPressed: openAppSettings),
        );
        return false;
      }
    }

    // (2) Bluetooth adapter ON
    if (_adapterState != BluetoothAdapterState.on) {
      _showSnack('Turn on Bluetooth to scan.');
      return false;
    }

    // (3) Many Android 10/11 (and some OEM skins) require GPS ON for scans
    if (!await _isLocationServiceEnabled()) {
      _showSnack(
        'Enable Location services (GPS) to scan nearby BLE devices.',
        action: SnackBarAction(label: 'Settings', onPressed: openAppSettings),
      );
      return false;
    }

    return true;
  }

  // ===== Scanning =====

  bool _matchesDhruvant(ScanResult r) {
    final adv = r.advertisementData.advName;
    final plat = r.device.platformName;
    final name = (adv.isNotEmpty ? adv : plat).trim();
    return name.startsWith(_kDhruvantPrefix);
  }

  Future<void> _startScan() async {
    if (_scanning) return; // guard rapid taps
    if (!await _ensureReadyToScan()) return;

    _results.clear();
    if (mounted) setState(() {});

    await _scanSub?.cancel();
    _throttle?.cancel();
    _throttle = null;

    _scanSub = FlutterBluePlus.scanResults.listen((list) {
      for (final r in list) {
        if (_matchesDhruvant(r)) {
          _results[r.device.remoteId] = r; // de-dupe by MAC
        }
      }
      // Throttle rebuilds (~4 fps)
      if (_throttle?.isActive ?? false) return;
      _throttle = Timer(const Duration(milliseconds: 250), () {
        if (mounted) setState(() {});
      });
    });

    try {
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 45),
        androidScanMode: AndroidScanMode.lowLatency,
        // Stronger filter if your devices advertise a known service:
        // withServices: [_kDhruvantService],
        // Some plugin versions support name/keyword filters; uncomment if available:
        // withKeywords: [_kDhruvantPrefix],
        // withNames:    [_kDhruvantPrefix],
      );
      if (_scanSub != null) {
        FlutterBluePlus.cancelWhenScanComplete(_scanSub!);
      }
    } on PlatformException catch (e) {
      final msg = (e.code == 'startScan')
          ? 'Enable Location services (GPS) in system settings, then try again.'
          : (e.message ?? 'Scan failed.');
      _showSnack(msg);
    } catch (_) {
      _showSnack('Scan failed. Check Bluetooth & Location.');
    }
  }

  Future<void> _stopScan() async {
    try {
      await FlutterBluePlus.stopScan();
    } finally {
      await _scanSub?.cancel();
      _scanSub = null;
    }
  }

  void _showSnack(String msg, {SnackBarAction? action}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(SnackBar(content: Text(msg), action: action));
  }

  // ===== UI =====

  @override
  Widget build(BuildContext context) {
    final items = _results.values
        .where(_matchesDhruvant)
        .toList()
      ..sort((a, b) => b.rssi.compareTo(a.rssi));

    return Scaffold(
      appBar: AppBar(
        title: const Text('BLE Devices'),
        actions: [
          IconButton(
            tooltip: _scanning ? 'Stop scan' : 'Scan',
            icon: Icon(_scanning ? Icons.stop : Icons.bluetooth_searching),
            onPressed: _scanning ? _stopScan : _startScan,
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(3),
          child: _scanning
              ? const LinearProgressIndicator(minHeight: 3)
              : const SizedBox(height: 3),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () async => _startScan(),
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            _AdapterBanner(state: _adapterState),
            const SizedBox(height: 8),
            const _SectionHeader(
              title: 'Nearby Dhruvant Devices',
              subtitle:
              'Only devices named Dhruvant_XX are shown. On Android 11, GPS must be ON.',
            ),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    _scanning
                        ? 'Scanning…'
                        : 'No Dhruvant_ devices yet. Tap Scan or pull to refresh.',
                  ),
                ),
              ),
            ...items.map((r) => Card(
              child: ListTile(
                leading: const Icon(Icons.memory),
                title: Text(_bleNameOf(r)),
                subtitle: Text([
                  'MAC: ${r.device.remoteId.str}',
                  if (r.advertisementData.connectable) 'Connectable',
                ].join(' • ')),
                trailing: Text('${r.rssi} dBm'),
                onTap: () async {
                  await _stopScan(); // stop before navigating
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DeviceDetailPage(result: r),
                    ),
                  );
                  if (mounted) _startScan(); // optional auto-resume
                },
              ),
            )),
          ],
        ),
      ),
    );
  }

  String _bleNameOf(ScanResult r) {
    if (r.device.platformName.isNotEmpty) return r.device.platformName;
    if (r.advertisementData.advName.isNotEmpty) {
      return r.advertisementData.advName;
    }
    return 'Unknown';
  }
}

class _AdapterBanner extends StatelessWidget {
  final BluetoothAdapterState state;
  const _AdapterBanner({required this.state});

  @override
  Widget build(BuildContext context) {
    if (state == BluetoothAdapterState.on) return const SizedBox.shrink();
    final text = switch (state) {
      BluetoothAdapterState.off => 'Bluetooth is OFF',
      BluetoothAdapterState.unauthorized => 'Bluetooth not authorized',
      BluetoothAdapterState.unavailable => 'Bluetooth unavailable on this device',
      _ => 'Bluetooth state: $state',
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.shade100,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        const Icon(Icons.info_outline),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ]),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  const _SectionHeader({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        Text(
          subtitle,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: Colors.grey),
        ),
        const SizedBox(height: 8),
      ],
    ),
  );
}
