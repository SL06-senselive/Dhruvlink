// lib/device_session_page.dart
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter/foundation.dart';

import 'utils/ble_decoders.dart' show GnssReading, parseGnssLlaTime; // fallback only
import 'models/char_tile_data.dart';
import 'tabs/diagnostics_tab.dart';
import 'tabs/device_tab.dart';
import 'tabs/config_tab.dart';
import 'tabs/notification_tab.dart';

class BleSessionPage extends StatefulWidget {
  final BluetoothDevice device;
  final String initialName;
  final int? initialRssi;

  const BleSessionPage({
    super.key,
    required this.device,
    required this.initialName,
    this.initialRssi,
  });

  @override
  State<BleSessionPage> createState() => _BleSessionPageState();
}

// ----------------------------- Auth-gated Session ----------------------------

enum _Phase { connecting, discovering, authenticating, ready, authFailed }

typedef CharMatch = bool Function(Guid uuid);
typedef CharOnValue = void Function(CharTileData t, List<int> value);

class CharSpec {
  final CharMatch match;
  final String label;
  final bool autoNotify; // subscribe if notify/indicate available
  final bool switchToNotificationsOnEvent; // jump tab when a new value arrives
  final bool watchInNotifications; // highlight in NotificationTab
  final Duration? pollEvery; // (not used anymore; kept for compat)
  final CharOnValue? onValue; // parser/side-effects per update

  const CharSpec({
    required this.match,
    required this.label,
    this.autoNotify = false,
    this.switchToNotificationsOnEvent = false,
    this.watchInNotifications = false,
    this.pollEvery,
    this.onValue,
  });
}

class _BleSessionPageState extends State<BleSessionPage> {
  // --------------------------- Connection & Phase ---------------------------
  BluetoothConnectionState _connState = BluetoothConnectionState.disconnected;
  StreamSubscription<BluetoothConnectionState>? _connSub;

  _Phase _phase = _Phase.connecting;
  bool _busy = false;
  bool _userDisconnect = false;

  Timer? _reconnectTimer;
  int _retries = 0;

  // Tabs: 0 = Diagnostics, 1 = Device, 2 = Config, 3 = Notifications
  int _navIndex = 1;

  Timer? _uiCoalesceTimer;
  bool _uiDirty = false;

  void _markUiDirty() {
    if (!mounted) return;

    // already scheduled -> do nothing
    if (_uiDirty) return;

    _uiDirty = true;
    _uiCoalesceTimer ??= Timer(const Duration(milliseconds: 200), () {
      _uiCoalesceTimer = null;
      if (!mounted) return;

      _uiDirty = false;
      setState(() {});
    });
  }




  // --------------------------- Tiles & Data ---------------------------------
  // Keyed as "service::char"
  final Map<String, CharTileData> _tiles = {};

  // For nRF text testing: decoded strings per characteristic
  final Map<Guid, String> _charTexts = {};

  // GNSS
  GnssReading? _gnssReading; // fallback (kept)
  CharTileData? _gnssTile;

  List<int>? _satcomLocationPayload;


  // GNSS ascii sentence support
  String? _gnssAscii; // last parsed "LAT:...,LON:...,ALT:..."
  String _gnssBuf = ''; // buffer for chunked frames
  final RegExp _gnssPattern = RegExp(
    r'LAT\s*:\s*([+-]?\d+(?:\.\d+)?)\s*,\s*LON\s*:\s*([+-]?\d+(?:\.\d+)?)\s*,\s*ALT\s*:\s*([+-]?\d+(?:\.\d+)?)',
    caseSensitive: false,
  );

  // Authentication (A005)
  bool _authRequired = false;
  bool _isAuthed = false;
  CharTileData? _authWriteTile; // 0xA051
  CharTileData? _authStatusTile; // 0xA052
  Timer? _authPollTimer;
  DateTime? _authStart;

  // SOS
  CharTileData? _sosTile; // 0xA041 (A004)

  // SOS status (A004::A042)
  CharTileData? _sosStatusTile; // 0xA042
  Timer? _sosStatusTimer;
  int _sosStatus = 0; // 0=IDLE..4=FAILED
  String _sosStatusText = 'IDLE';

  // UI lock after SOS press (button frozen)
  bool _sosProcessing = false;

  // 30s "arm window" while waiting for A042 to move from 0→non-zero
  bool _sosWindowActive = false;
  Timer? _sosWindowTimer;

  // Notifications stream + watchlist
  final _notifyCtrl = StreamController<CharTileData>.broadcast();
  final Set<String> _watchUuids = {};

  // --------------------------- Constants ------------------------------------
  static const _kAuthString = 'DHRUVANT_AUTH_GWMPSGHT';
  static const _kAuthAck = 'AUTH_SUCCESS';
  static const _kAuthFail = 'AUTH_FAILED';
  static const _kAuthFailAlt = 'AUTH_FAIL';

  // --------------------------- Spec Registry --------------------------------

  static bool _suffix(Guid u, String last4) => _charSuffix4(u) == last4;


  void _onSatcomLocation(CharTileData t, List<int> v) {
    if (v.isEmpty) return;

    // Handle MTU chunking if needed
    if (v.length != 14) {
      _log('SatCom payload ignored (len=${v.length})');
      return;
    }

    _satcomLocationPayload = List<int>.from(v);
    _log('SatCom location payload received');

    if (!mounted) return;
    _markUiDirty();
  }


  // GNSS value handler: decode ASCII "LAT:..,LON:..,ALT:.."
  void _onGnssValue(CharTileData t, List<int> v) {
    final chunk = String.fromCharCodes(v)
        .replaceAll('\x00', '')
        .replaceAll('\r', '')
        .replaceAll('\n', '');
    if (chunk.isEmpty) return;

    _gnssBuf += chunk;

    final m = _gnssPattern.firstMatch(_gnssBuf);
    if (m != null) {
      _gnssAscii = m.group(0)!.trim();
      // keep only tail after the match so buffer doesn't grow forever
      _gnssBuf = _gnssBuf.substring(m.end);
      if (!mounted) return;
      _markUiDirty();
    }

    // optional: still support your old binary format if firmware sometimes sends it
    final fix = parseGnssLlaTime(v);
    if (fix != null) {
      _gnssReading = fix;
      _markUiDirty();
    }

  }

  late final List<CharSpec> _specs = [
    // Config/Diag style
    CharSpec(match: (u) => _suffix(u, 'a011'), label: 'Transmission Frequency'),
    CharSpec(match: (u) => _suffix(u, 'a012'), label: 'Domain Name'),
    CharSpec(match: (u) => _suffix(u, 'a013'), label: 'Server IP'),
    CharSpec(match: (u) => _suffix(u, 'a014'), label: 'Server Port'),
    CharSpec(match: (u) => _suffix(u, 'a015'), label: 'APN'),
    CharSpec(match: (u) => _suffix(u, 'a021'), label: 'Battery Voltage'),
    CharSpec(match: (u) => _suffix(u, 'a022'), label: 'Power Source'),

    // Alerts
    CharSpec(
      match: (u) => _suffix(u, 'a023'),
      label: 'Device Reset Alert',
      autoNotify: true,
      switchToNotificationsOnEvent: true,
      watchInNotifications: true,
    ),
    CharSpec(match: (u) => _suffix(u, 'a024'), label: 'RSSI'),
    CharSpec(
      match: (u) => _suffix(u, 'a025'),
      label: 'ble Alert',
      autoNotify: true,
      switchToNotificationsOnEvent: true,
      watchInNotifications: true,
    ),
    CharSpec(
      match: (u) => _suffix(u, 'a026'),
      label: '4G Alert',
      autoNotify: true,
      switchToNotificationsOnEvent: true,
      watchInNotifications: true,
    ),

    // GNSS (A031)
    CharSpec(
      match: (u) => _suffix(u, 'a031'),
      label: 'GNSS Data',
      autoNotify: true,
      onValue: _onGnssValue,
    ),

    // SatCom Location Payload (14 bytes)
    CharSpec(
      match: (u) => _suffix(u, 'a032'), // <-- replace if UUID differs
      label: 'SatCom Location',
      autoNotify: true,
      switchToNotificationsOnEvent: true,
      watchInNotifications: true,
      onValue: _onSatcomLocation,
    ),


    // Debug stream quick-watch
    CharSpec(match: (u) => _suffix(u, 'a001'), label: 'A001', autoNotify: true, watchInNotifications: true),
    CharSpec(match: (u) => _suffix(u, 'a002'), label: 'A002', autoNotify: true, watchInNotifications: true),
    CharSpec(match: (u) => _suffix(u, 'a003'), label: 'A003', autoNotify: true, watchInNotifications: true),

    // SOS trigger (A004::A041) — write-only
    CharSpec(
      match: (u) => _suffix(u, 'a041'),
      label: 'SOS Trigger',
      watchInNotifications: true,
    ),

    // SOS status (A004::A042)
    CharSpec(
      match: (u) => _suffix(u, 'a042'),
      label: 'SOS Status',
      watchInNotifications: true,
    ),

    // Auth (A005)
    CharSpec(match: (u) => _suffix(u, 'a051'), label: 'Auth Write'),
    CharSpec(match: (u) => _suffix(u, 'a052'), label: 'Auth Status', watchInNotifications: true),
  ];

  // ----------------------------- Lifecycle -----------------------------------

  @override
  void initState() {
    super.initState();

    _connSub = widget.device.connectionState.listen((s) {
      if (!mounted) return;
      _log('state -> $s (userDisconnect=$_userDisconnect)');
      _connState = s;
      _markUiDirty();


      if (s == BluetoothConnectionState.connected) {
        _retries = 0;
        _stopReconnect();
      } else {
        if (!_userDisconnect) {
          _scheduleReconnect();
        } else {
          _safeSet(() => _busy = false);
        }
      }
    });

    _connectAndDiscover();
  }

  @override
  void dispose() {
    _connSub?.cancel();
    _stopReconnect();

    _authPollTimer?.cancel();
    _sosStatusTimer?.cancel();
    _sosWindowTimer?.cancel();

    for (final t in _tiles.values) {
      t.sub?.cancel();
    }
    _notifyCtrl.close();
    _uiCoalesceTimer?.cancel();
    _uiCoalesceTimer = null;
    super.dispose();
  }

  // ------------------------ Connect / Discover / Auth ------------------------

  Future<void> _connectAndDiscover() async {
    _userDisconnect = false;
    _safeSet(() {
      _busy = true;
      _phase = _Phase.connecting;
    });

    // reset state
    _tiles.clear();
    _charTexts.clear();

    _gnssReading = null;
    _gnssTile = null;
    _gnssAscii = null;
    _gnssBuf = '';

    _watchUuids.clear();

    _authRequired = false;
    _isAuthed = false;
    _authWriteTile = null;
    _authStatusTile = null;
    _authPollTimer?.cancel();
    _authStart = null;

    _sosTile = null;
    _sosStatusTile = null;
    _sosStatusTimer?.cancel();
    _sosStatusTimer = null;
    _sosStatus = 0;
    _sosStatusText = 'IDLE';
    _sosWindowTimer?.cancel();
    _sosWindowTimer = null;
    _sosWindowActive = false;
    _sosProcessing = false;

    _log('connectAndDiscover: begin');

    try {
      if (_connState != BluetoothConnectionState.connected) {
        await widget.device.connect(
          timeout: const Duration(seconds: 12),
          autoConnect: false,
        );
        _log('connected');
      }

      try {
        await widget.device.requestConnectionPriority(
          connectionPriorityRequest: ConnectionPriority.high,
        );
        _log('priority=high OK');
      } catch (e) {
        _log('priority=high FAIL: $e');
      }
      try {
        await widget.device.requestMtu(247);
        _log('mtu requested');
      } catch (e) {
        _log('mtu request FAIL: $e');
      }

      _safeSet(() => _phase = _Phase.discovering);

      final services = await widget.device.discoverServices();
      _log('services discovered = ${services.length}');

      for (final svc in services) {
        for (final ch in svc.characteristics) {
          if (_isServiceChanged(ch.uuid)) continue;

          final spec = _findSpec(ch.uuid);
          if (spec == null) continue;

          _log('char ${ch.uuid} [${spec.label}] props: ${_props(ch)} (svc=${svc.uuid})');

          final key = '${svc.uuid}::${ch.uuid}';
          final t = CharTileData(
            characteristic: ch,
            label: spec.label,
            canRead: ch.properties.read,
            canNotify: ch.properties.notify || ch.properties.indicate,
            canWrite: ch.properties.write || ch.properties.writeWithoutResponse,
          );
          _tiles[key] = t;

          // Fast references
          switch (spec.label) {
            case 'GNSS Data':
              _gnssTile = t;
              break;
            case 'Auth Write':
              _authWriteTile = t;
              break;
            case 'Auth Status':
              _authStatusTile = t;
              break;
            case 'SOS Trigger':
              _sosTile = t;
              break;
            case 'SOS Status':
              _sosStatusTile = t;
              break;
          }

          // Watchlist
          if (spec.watchInNotifications || _isA00x(ch.uuid)) {
            _watchUuids.add(ch.uuid.toString().toLowerCase());
          }

          // During discovery, only read AUTH chars (seed status) and seed-read GNSS if readable
          final isAuthChar = (spec.label == 'Auth Status' || spec.label == 'Auth Write');
          if (t.canRead && (isAuthChar || spec.label == 'GNSS Data')) {
            try {
              final v = await ch.read();
              t.lastValue = v;
              t.lastUpdated = DateTime.now();
              spec.onValue?.call(t, v);
              if (v.isNotEmpty) {
                _charTexts[ch.uuid] = _decodeAscii(v);
              }
              _notifyCtrl.add(t);
              _log('READ (seed) ${ch.uuid} [${spec.label}] len=${v.length}');
            } catch (e) {
              _log('READ (seed) FAIL ${ch.uuid} [${spec.label}]: $e');
            }
          }
        }
      }

      _authRequired = (_authWriteTile != null && _authStatusTile != null);
      _safeSet(() => _phase = _authRequired ? _Phase.authenticating : _Phase.ready);

      // Perform authentication if present (AUTO)
      if (_authRequired) {
        await _performAuthIfAvailable(); // auto-writes A051 and starts polling A052
        if (!_isAuthed) {
          _safeSet(() => _busy = false); // keep gate while polling
          return;
        }
      } else {
        // no auth char present -> proceed directly
        await _enableAfterAuth();
      }
    } catch (e) {
      _log('connectAndDiscover FAIL: $e');
      _safeSet(() => _busy = false);
      _scheduleReconnect();
    }
  }

  Future<void> _performAuthIfAvailable() async {
    if (!_authRequired) {
      _safeSet(() {
        _isAuthed = true;
        _phase = _Phase.ready;
      });
      return;
    }
    if (_connState != BluetoothConnectionState.connected) return;
    if (_authWriteTile == null || _authStatusTile == null) return;

    try {
      _safeSet(() => _phase = _Phase.authenticating);

      // 1) AUTO: write credential to A051 immediately
      _log('AUTH: writing credential (${_kAuthString.length} bytes) to A051');
      final ok = await writeAndRefresh(
        _authWriteTile!,
        _kAuthString.codeUnits,
        preferWithResponse: true,
      );

      if (!ok) {
        _log('AUTH: write to A051 failed');
        _safeSet(() {
          _isAuthed = false;
          _phase = _Phase.authenticating; // allow retry
        });
        return;
      }

      // 2) Start watching A052 (notify if possible, else poll)
      _startAuthWatching();
    } catch (e) {
      _log('AUTH: exception $e');
      _safeSet(() {
        _isAuthed = false;
        _phase = _Phase.authenticating; // stay on gate; user can retry
      });
    }
  }

  void _startAuthWatching() {
    // stop any previous watcher
    _authPollTimer?.cancel();

    if (_authStatusTile == null) {
      _log('AUTH: A052 missing; cannot watch status');
      _safeSet(() {
        _isAuthed = false;
        _phase = _Phase.authFailed;
      });
      return;
    }

    _authStart = DateTime.now();

    // Helper: process a052 payload
    Future<void> handleStatus(List<int> bytes) async {
      final status = String.fromCharCodes(bytes).trim();
      _log('AUTH STATUS: "$status"');

      if (status.contains(_kAuthAck)) {
        // success
        _authPollTimer?.cancel();
        // if we subscribed, also stop notifications
        try {
          await _authStatusTile!.characteristic.setNotifyValue(false);
        } catch (_) {}
        _safeSet(() => _isAuthed = true);
        await _enableAfterAuth();
        return;
      }

      if (status.contains(_kAuthFail) || status.contains(_kAuthFailAlt)) {
        _authPollTimer?.cancel();
        try {
          await _authStatusTile!.characteristic.setNotifyValue(false);
        } catch (_) {}
        _safeSet(() {
          _isAuthed = false;
          _phase = _Phase.authFailed;
        });
      }
    }

    final ch = _authStatusTile!.characteristic;
    final canNotify = ch.properties.notify || ch.properties.indicate;

    // Prefer notifications/indications if the firmware exposes them
    if (canNotify) {
      _log('AUTH: using NOTIFY/INDICATE on A052');
      // cancel any prior sub
      _authStatusTile!.sub?.cancel();
      _authStatusTile!.sub = ch.value.listen((bytes) async {
        if (!mounted) return;
        await handleStatus(bytes);
      });

      ch.setNotifyValue(true).then((_) async {
        // Seed one read right after enabling notify to catch current state
        try {
          final v = await ch.read();
          await handleStatus(v);
        } catch (e) {
          _log('AUTH: initial read of A052 after notify failed: $e');
        }
      }).catchError((e) {
        _log('AUTH: failed to enable notify on A052: $e');
        // Fallback to polling if CCCD write fails
        _startAuthPollingFallback(handleStatus);
      });
    } else {
      // If no notify, poll by reading every 2 seconds
      _log('AUTH: NOTIFY unavailable on A052; falling back to polling');
      _startAuthPollingFallback(handleStatus);
    }
  }

  void _startAuthPollingFallback(Future<void> Function(List<int>) handleStatus) {
    _authPollTimer?.cancel();

    _authPollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!mounted || _connState != BluetoothConnectionState.connected) return;

      // 60s timeout
      final elapsed = DateTime.now().difference(_authStart ?? DateTime.now());
      if (elapsed.inSeconds >= 60) {
        _log('AUTH: timeout after 60s (polling)');
        _authPollTimer?.cancel();
        _safeSet(() {
          _isAuthed = false;
          _phase = _Phase.authFailed;
        });
        return;
      }

      try {
        final v = await _authStatusTile!.characteristic.read();
        await handleStatus(v);
      } catch (e) {
        _log('AUTH: polling read error on A052: $e'); // keep trying until timeout
      }
    });
  }

  Future<void> _enableAfterAuth() async {
    // After authentication succeeds, seed reads & subscriptions for ALL non-auth chars.
    for (final entry in _tiles.entries) {
      final t = entry.value;
      final spec = _findSpec(t.characteristic.uuid);
      if (spec == null) continue;

      // Skip auth chars here (already handled)
      if (spec.label != 'Auth Status' && spec.label != 'Auth Write') {
        if (t.canRead) {
          try {
            final v = await t.characteristic.read();
            t.lastValue = v;
            t.lastUpdated = DateTime.now();
            spec.onValue?.call(t, v);
            if (v.isNotEmpty) {
              _charTexts[t.characteristic.uuid] = _decodeAscii(v);
            }
            _notifyCtrl.add(t);
            _log('POST-AUTH READ ${t.characteristic.uuid} [${spec.label}] len=${v.length}');
          } catch (e) {
            _log('POST-AUTH READ FAIL ${t.characteristic.uuid} [${spec.label}]: $e');
          }
        }
      }

      if (spec.autoNotify && t.canNotify) {
        await _subscribe(t, spec);
      }
    }

    // Seed initial SOS status if available
    if (_sosStatusTile != null) {
      await _readSosStatusOnce();
    }

    _safeSet(() {
      _busy = false;
      _phase = _Phase.ready;
    });
  }

  Future<void> _disconnect() async {
    _userDisconnect = true;
    _stopReconnect();
    _authPollTimer?.cancel();
    _sosStatusTimer?.cancel();
    _sosWindowTimer?.cancel();

    for (final t in _tiles.values) {
      await t.sub?.cancel();
      t.sub = null;
      t.isNotifying = false;
    }

    try {
      await widget.device.disconnect();
    } catch (_) {}

    _safeSet(() => _busy = false);
  }

  // ----------------------------- Read/Write Helpers --------------------------

  Future<void> _readTile(CharTileData t) async {
    if (!mounted) return;
    if (_connState != BluetoothConnectionState.connected) return;
    try {
      final v = await t.characteristic.read();
      t.lastValue = v;
      t.lastUpdated = DateTime.now();
      _markUiDirty();

      if (v.isNotEmpty) {
        _charTexts[t.characteristic.uuid] = _decodeAscii(v);
      }
      final spec = _findSpec(t.characteristic.uuid);
      spec?.onValue?.call(t, v); // run any per-char parser
      _notifyCtrl.add(t);
    } catch (e) {
      _log('READ one FAIL ${t.characteristic.uuid}: $e');
    }
  }

  Future<void> _readTiles(Iterable<CharTileData> tiles) async {
    for (final t in tiles) {
      await _readTile(t);
    }
  }

  Future<bool> writeAndRefresh(
      CharTileData t,
      List<int> payload, {
        bool preferWithResponse = true,
      }) async {
    if (!mounted) return false;
    if (_connState != BluetoothConnectionState.connected) return false;

    // Allow auth write even while busy; block others.
    if (_busy && t.label != 'Auth Write') return false;

    // Block writes until authenticated (except the auth write itself)
    if (!_isAuthed && t.label != 'Auth Write') {
      _log('WRITE blocked: not authenticated');
      _showSnack('Not authenticated', isError: true);
      return false;
    }

    _safeSet(() => _busy = true);
    try {
      // Determine MTU and chunk size
      int mtu = 23;
      try {
        // ignore: deprecated_member_use
        mtu = widget.device.mtuNow;
        if (mtu <= 0) mtu = 23;
      } catch (_) {}
      final maxChunk = (mtu - 3).clamp(1, 240);
      _log('WRITE ${t.characteristic.uuid} [${t.label}] len=${payload.length} mtu=$mtu chunk=$maxChunk');

      final props = t.characteristic.properties;
      final bool canWWR = props.write;
      final bool canWWoR = props.writeWithoutResponse;

      final bool withResponse;
      if (canWWR && canWWoR) {
        withResponse = preferWithResponse;
      } else if (canWWR) {
        withResponse = true;
      } else if (canWWoR) {
        withResponse = false;
      } else {
        withResponse = true;
      }

      for (int i = 0; i < payload.length; i += maxChunk) {
        final end = (i + maxChunk > payload.length) ? payload.length : i + maxChunk;
        final chunk = payload.sublist(i, end);
        await t.characteristic.write(chunk, withoutResponse: !withResponse);
        _log('  -> wrote ${chunk.length} bytes');
        if (!withResponse) {
          await Future.delayed(const Duration(milliseconds: 30));
        }
      }

      // Read-after-write (if readable)
      if (t.canRead) {
        try {
          final v = await t.characteristic.read();
          t.lastValue = v;
          t.lastUpdated = DateTime.now();
          if (t.label == 'GNSS Data') {
            _onGnssValue(t, v);
          }
          _markUiDirty();


          if (v.isNotEmpty) {
            _charTexts[t.characteristic.uuid] = _decodeAscii(v);
          }
          _notifyCtrl.add(t);
        } catch (e) {
          _log('READ-AFTER-WRITE FAIL ${t.characteristic.uuid} [${t.label}]: $e');
        }
      }

      return true;
    } catch (e) {
      _log('WRITE FAIL ${t.characteristic.uuid} [${t.label}]: $e');
      return false;
    } finally {
      _safeSet(() => _busy = false);
    }
  }

  // ----------------------- Notify / Reconnect --------------------------------

  Future<void> _subscribe(CharTileData t, CharSpec spec) async {
    await t.sub?.cancel();
    t.sub = t.characteristic.value.listen((bytes) {
      if (!mounted) return;
      _log('NOTIFY ${t.characteristic.uuid} [${spec.label}] len=${bytes.length}');

      t.lastValue = bytes;
      t.lastUpdated = DateTime.now();
      _markUiDirty();


      if (bytes.isNotEmpty) {
        _charTexts[t.characteristic.uuid] = _decodeAscii(bytes);
      }

      spec.onValue?.call(t, bytes);
      _notifyCtrl.add(t);

      if (_connState == BluetoothConnectionState.connected &&
          spec.switchToNotificationsOnEvent &&
          _navIndex != 3) {
        _navIndex = 3;
        _markUiDirty();

      }

    });

    try {
      await t.characteristic.setNotifyValue(true);
      t.isNotifying = true;
      _log('CCCD write OK for ${t.characteristic.uuid} [${spec.label}]');
    } catch (e) {
      _log('CCCD write FAIL for ${t.characteristic.uuid} [${spec.label}]: $e');
      await t.sub?.cancel();
      t.sub = null;
      t.isNotifying = false;
    }

    // Optional seed read after subscribe
    if (t.canRead) {
      try {
        final v = await t.characteristic.read();
        t.lastValue = v;
        t.lastUpdated = DateTime.now();
        _markUiDirty();

        if (v.isNotEmpty) {
          _charTexts[t.characteristic.uuid] = _decodeAscii(v);
        }
        spec.onValue?.call(t, v);
        _notifyCtrl.add(t);
      } catch (e) {
        _log('POST-SUB READ FAIL ${t.characteristic.uuid} [${spec.label}]: $e');
      }
    }
  }

  void _scheduleReconnect() {
    if (!mounted) return;
    if (_connState == BluetoothConnectionState.connected) return;
    if (_userDisconnect) return;

    final delays = [2, 4, 8, 16, 20];
    final delay = Duration(seconds: delays[_retries.clamp(0, delays.length - 1)]);
    _log('schedule reconnect in ${delay.inSeconds}s (try=$_retries)');
    _retries = (_retries + 1).clamp(0, delays.length - 1);

    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () async {
      if (!mounted) return;
      await _connectAndDiscover();
    });
  }

  void _stopReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  // ------------------------------ SOS STATUS HELPERS -------------------------

  String _mapSosStatus(int code) {
    switch (code) {
      case 0:
        return 'IDLE';
      case 1:
        return 'ALERTED';
      case 2:
        return 'SENDING…';
      case 3:
        return 'SENT';
      case 4:
        return 'FAILED';
      default:
        return 'UNKNOWN';
    }
  }

  /// Start 30s arm window + freeze button
  void _startSosProcessingLock() {
    _sosWindowTimer?.cancel();

    _safeSet(() {
      _sosProcessing = true; // button disabled
    });

    _sosWindowActive = true;
    _sosWindowTimer = Timer(const Duration(seconds: 30), () {
      if (!mounted) return;
      _sosWindowActive = false;

      // If still IDLE after 30s -> treat as timeout/failure and unlock
      if (_sosStatus == 0) {
        _safeSet(() {
          _sosProcessing = false; // allow retry
          _sosStatus = 4;
          _sosStatusText = _mapSosStatus(4);
        });
      }
    });
  }

  void _stopSosProcessingLock() {
    _sosWindowTimer?.cancel();
    _sosWindowTimer = null;
    _sosWindowActive = false;
    if (!_sosProcessing) return;
    _safeSet(() => _sosProcessing = false);
  }

  Future<void> _readSosStatusOnce() async {
    if (_sosStatusTile == null) return;
    if (_connState != BluetoothConnectionState.connected) return;

    try {
      final v = await _sosStatusTile!.characteristic.read();
      if (v.isEmpty) return;

      final raw = _decodeAscii(v).trim(); // "0", "1", "2", "3", "4"
      final code = int.tryParse(raw) ?? 0;
      final prev = _sosStatus;

      // 0 -> non-zero inside window = device has reacted
      if (_sosWindowActive && prev == 0 && code != 0) {
        _sosWindowTimer?.cancel();
        _sosWindowTimer = null;
        _sosWindowActive = false;
        // keep _sosProcessing = true (button frozen) until it returns to 0
      }

      _sosStatus = code;
      _sosStatusText = _mapSosStatus(code);
      _markUiDirty();

      _log('SOS STATUS: raw="$raw" code=$code text=$_sosStatusText');

      // non-zero -> 0 means SOS cycle completed => unlock button
      if (code == 0 && prev != 0) {
        _stopSosProcessingLock();
      }
    } catch (e) {
      _log('SOS STATUS read FAIL: $e');
    }
  }

  void _startSosStatusWatch() {
    _sosStatusTimer?.cancel();

    if (_sosStatusTile == null) {
      _log('SOS STATUS: A042 not found, cannot watch');
      return;
    }

    final start = DateTime.now();

    // Immediate first read
    _readSosStatusOnce();

    _sosStatusTimer = Timer.periodic(const Duration(seconds: 5), (timer) async {
      if (!mounted || _connState != BluetoothConnectionState.connected) {
        timer.cancel();
        return;
      }

      final elapsed = DateTime.now().difference(start);
      if (elapsed.inMinutes >= 3) {
        _log('SOS STATUS: polling timeout after 3 minutes');
        timer.cancel();
        return;
      }

      await _readSosStatusOnce();

      // If window is over and we are no longer "processing", cycle is done
      if (!_sosWindowActive && !_sosProcessing) {
        _log('SOS STATUS: cycle ended; stopping watch');
        timer.cancel();
      }
    });
  }

  // ------------------------------ SOS ----------------------------------------

  Future<void> _sendSos() async {
    if (_sosTile == null) return;

    // Some firmwares might not expose A042; handle fallback
    final hasStatusChar = _sosStatusTile != null;

    final payload = ascii.encode('SEND_SOS'); // UTF-8 text

    // Freeze button + start 30s window while we wait for A042 to move away from 0
    if (hasStatusChar) {
      _startSosProcessingLock();
    }

    final ok = await writeAndRefresh(_sosTile!, payload, preferWithResponse: true);

    if (!ok) {
      _log('SOS WRITE failed');
      if (hasStatusChar) {
        // Write failed → mark failure & allow retry
        _safeSet(() {
          _sosStatus = 4;
          _sosStatusText = _mapSosStatus(4);
        });
        _stopSosProcessingLock();
      }
      return;
    }

    if (!hasStatusChar) {
      // No A042 – just a fire-and-forget SOS
      _log('SOS sent without status characteristic');
      return;
    }

    // Start polling A042 every 2s until:
    //  - timeout, or
    //  - status went non-zero then back to 0 (cycle complete)
    _startSosStatusWatch();
  }

  // --------------------------------- UI --------------------------------------

  @override
  Widget build(BuildContext context) {
    // Failed page
    if (_phase == _Phase.authFailed) {
      return Scaffold(
        appBar: AppBar(title: const Text('BLE session')),
        body: _AuthFailed(
          onRetry: () async {
            await _connectAndDiscover();
          },
        ),
      );
    }

    // AUTH GATE: block main UI until _phase == ready
    if (_phase != _Phase.ready) {
      return Scaffold(
        appBar: AppBar(title: const Text('BLE session')),
        body: _AuthGate(
          phase: _phase,
          connected: _connState == BluetoothConnectionState.connected,
          onRetry: () async {
            if (_connState != BluetoothConnectionState.connected) {
              await _connectAndDiscover();
            } else {
              await _performAuthIfAvailable();
            }
          },
        ),
      );
    }

    final tiles = _tiles.values.toList()..sort((a, b) => a.label.compareTo(b.label));
    final Guid? gnssUuid = _gnssTile?.characteristic.uuid;

    return Scaffold(
      appBar: AppBar(
        title: const Text('BLE session'),
        centerTitle: false,
        actions: [
          if (_connState == BluetoothConnectionState.connected)
            TextButton(
              onPressed: _busy ? null : _confirmAndDisconnect,
              child: const Text('Disconnect', style: TextStyle(color: Colors.redAccent)),
            )
          else
            TextButton(
              onPressed: _busy ? null : _connectAndDiscover,
              child: const Text('Reconnect'),
            ),
        ],
        bottom: _buildAppBarBottom(),
      ),
      body: _busy ? _loading() : _buildCurrentTab(tiles, gnssUuid),
      bottomNavigationBar: SafeArea(
        top: false,
        child: BottomNavigationBar(
          type: BottomNavigationBarType.fixed,
          currentIndex: _navIndex,
          onTap: (i) => _safeSet(() => _navIndex = i),
          items: const [
            BottomNavigationBarItem(icon: Icon(Icons.health_and_safety), label: 'Diagnostics'),
            BottomNavigationBarItem(icon: Icon(Icons.memory), label: 'Device'),
            BottomNavigationBarItem(icon: Icon(Icons.tune), label: 'Config'),
            BottomNavigationBarItem(icon: Icon(Icons.notifications), label: 'Notifications'),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBarBottom() {
    final busyBar = _busy ? const LinearProgressIndicator(minHeight: 3) : const SizedBox.shrink();

    // Button enabled only when status = IDLE (0) and not processing
    final canSendSos = _connState == BluetoothConnectionState.connected &&
        _isAuthed &&
        _sosTile != null &&
        !_busy &&
        !_sosProcessing &&
        _sosStatus == 0;

    // Show spinner while:
    //  - in processing lock, or
    //  - device reports ALERTED / SENDING
    final bool sosActive = _sosProcessing || _sosStatus == 1 || _sosStatus == 2;

    // Label logic:
    //  - 0 & not processing -> BLE SOS (idle)
    //  - 0 & processing     -> Processing…
    //  - non-zero           -> show mapped status text
    final String sosLabel;
    if (_sosStatus == 0 && _sosProcessing) {
      sosLabel = 'BLE SOS – Processing…';
    } else if (_sosStatus == 0) {
      sosLabel = 'BLE SOS';
    } else {
      sosLabel = 'BLE SOS – $_sosStatusText';
    }

    final sos = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: FilledButton.icon(
          onPressed: canSendSos ? _sendSos : null,
          icon: sosActive
              ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
            ),
          )
              : const Icon(Icons.emergency),
          label: Text(sosLabel),
          style: FilledButton.styleFrom(
            backgroundColor: Colors.redAccent,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          ),
        ),
      ),
    );

    final double h = _busy ? 59.0 : 56.0;
    return PreferredSize(
      preferredSize: Size.fromHeight(h),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_busy) busyBar,
          sos,
        ],
      ),
    );
  }

  Widget _loading() => const Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircularProgressIndicator(),
        SizedBox(height: 12),
        Text('Connecting & discovering…'),
      ],
    ),
  );

  Widget _buildCurrentTab(List<CharTileData> tiles, Guid? gnssUuid) {
    switch (_navIndex) {
      case 0:
        return DiagnosticsTab(
          tiles: tiles,
          connected: _connState == BluetoothConnectionState.connected,
          name: widget.initialName,
          id: widget.device.remoteId.str,
          rssi: widget.initialRssi,
          onReadOne: _readTile,
          onReadAllSelected: (selected) => _readTiles(selected),
        );
      case 1:
        return DeviceTab(
          name: widget.initialName,
          id: widget.device.remoteId.str,
          rssi: widget.initialRssi,
          connected: _connState == BluetoothConnectionState.connected,
          gnss: _gnssReading, // fallback
          gnssUuid: gnssUuid,
          gnssText: _gnssAscii, // ASCII sentence
          satcomLocationPayload: _satcomLocationPayload,
          onReloadGnss: (_connState == BluetoothConnectionState.connected && _gnssTile != null)
              ? () => _readTile(_gnssTile!)
              : null,
        );
      case 2:
        return ConfigTab(
          tiles: tiles,
          connected: _connState == BluetoothConnectionState.connected,
          name: widget.initialName,
          id: widget.device.remoteId.str,
          rssi: widget.initialRssi,
          onWriteHex: (t, bytes) => writeAndRefresh(t, bytes, preferWithResponse: true),
          onReadAllSelected: (List<CharTileData> list) => _readTiles(list),
        );
      case 3:
        return NotificationTab(
          tiles: tiles,
          connected: _connState == BluetoothConnectionState.connected,
          onNotifyStream: _notifyCtrl.stream,
          watchUuids: _watchUuids,
          showSnackOnWatched: false,
        );
      default:
        return DeviceTab(
          name: widget.initialName,
          id: widget.device.remoteId.str,
          rssi: widget.initialRssi,
          connected: _connState == BluetoothConnectionState.connected,
          gnss: _gnssReading,
          gnssUuid: gnssUuid,
          gnssText: _gnssAscii,
          satcomLocationPayload: _satcomLocationPayload,

        );
    }
  }

  // ------------------------------ Helpers ------------------------------------

  CharSpec? _findSpec(Guid uuid) {
    for (final s in _specs) {
      if (s.match(uuid)) return s;
    }
    return null;
  }

  static String _charSuffix4(Guid uuid) {
    final head = uuid.toString().split('-').first.toLowerCase();
    return head.length >= 4 ? head.substring(head.length - 4) : head;
  }

  bool _isServiceChanged(Guid u) => u.toString().toLowerCase().startsWith('00002a05-');

  // legacy group A001/A002/A003 quick-watch
  bool _isA00x(Guid uuid) {
    final s = _charSuffix4(uuid);
    return s == 'a001' || s == 'a002' || s == 'a003';
  }

  String _hex(List<int> b, {int max = 64}) {
    final n = b.length <= max ? b.length : max;
    final s = b.take(n).map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ');
    return b.length <= max ? s : '$s …(+${b.length - max})';
  }

  // Decode ASCII/UTF-8 text sent from nRF, strip trailing zeros
  String _decodeAscii(List<int> data) {
    final cleaned = data.where((b) => b != 0).toList();
    try {
      return utf8.decode(cleaned);
    } catch (_) {
      // Fallback: hex string if not valid UTF-8
      return _hex(data);
    }
  }

  void _log(String msg) => debugPrint('[ble] $msg');

  String _props(BluetoothCharacteristic c) {
    final p = c.properties;
    final parts = <String>[
      if (p.read) 'read',
      if (p.write) 'write',
      if (p.writeWithoutResponse) 'wwr',
      if (p.notify) 'notify',
      if (p.indicate) 'indicate',
      if (p.broadcast) 'bcast',
      if (p.authenticatedSignedWrites) 'signed',
    ];
    return parts.join(',');
  }

  void _safeSet(void Function() fn) {
    if (!mounted) return;
    setState(fn);
  }

  Future<bool> _showDisconnectConfirm() async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        title: const Text('Disconnect?'),
        content: const Text('Are you sure you want to disconnect from this device?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Disconnect', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _confirmAndDisconnect() async {
    if (await _showDisconnectConfirm()) {
      await _disconnect();
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? Colors.red : null),
    );
  }
}

// ------------------------------ Auth Gate UI --------------------------------

class _AuthGate extends StatelessWidget {
  final _Phase phase;
  final bool connected;
  final VoidCallback onRetry;

  const _AuthGate({
    required this.phase,
    required this.connected,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final title = switch (phase) {
      _Phase.connecting => 'Connecting…',
      _Phase.discovering => 'Discovering services…',
      _Phase.authenticating => 'Authenticating…',
      _Phase.ready => 'Ready',
      _Phase.authFailed => 'Authentication failed', // not shown here
    };

    final showRetry = connected && (phase == _Phase.authenticating);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              connected
                  ? (phase == _Phase.authenticating
                  ? 'Please wait while we complete the secure handshake.'
                  : 'Preparing session…')
                  : 'Waiting for BLE connection…',
              textAlign: TextAlign.center,
            ),
            if (showRetry) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry Authentication'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ------------------------------ Auth Failed UI -------------------------------

class _AuthFailed extends StatelessWidget {
  final VoidCallback onRetry;
  const _AuthFailed({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 12),
            Text('Authentication failed', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text(
              'We could not complete authentication. '
                  'Please ensure the device is ready and try again.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
