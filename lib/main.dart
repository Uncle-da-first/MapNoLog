import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

/// --------------------------------------------------------------------
/// MapNoLog — Privacy layer for map apps.
/// --------------------------------------------------------------------
/// Core idea (MVP):
///   • Show the user their REAL position on screen (so navigation stays usable).
///   • Feed map/traffic services a FUZZED position (±300–800 m, rotated every 2 min).
///   • Traffic/jam data stays real because it's requested for the fuzzed zone.
///   • Nothing leaves the device — no server, no account, no telemetry.
/// --------------------------------------------------------------------

void main() {
  runApp(const MapNoLogApp());
}

class MapNoLogApp extends StatelessWidget {
  const MapNoLogApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MapNoLog',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0F0F11),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF1D9E75),
          secondary: Color(0xFF1565C0),
        ),
      ),
      home: const MainMixerScreen(),
    );
  }
}

/// ====================================================================
/// LocationFuzzer — non-linear privacy engine (secure, speed-capped)
/// ====================================================================
///
/// Protection model:
///   • Real GPS stays on screen (navigation usable).
///   • Map/traffic services receive a FUZZED position.
///   • Traffic/jam data stays real because it's requested for the fuzzed zone.
///   • Nothing leaves the device — no server, no account, no telemetry.
///
/// Why non-linear:
///   • Simple linear offset (±fixed meters) can be averaged out over time —
///     an attacker collecting many fuzzed points converges to the real fix.
///   • Here we add:
///     1. Random.secure() — harder to reconstruct PRNG state.
///     2. Dual-frequency drift + random phases — envelope is harder to subtract.
///     3. Soft bearing walk (~±7°) — track looks natural, not jittery.
///     4. Speed cap on fuzzed point — no teleports between updates.
///     5. Auto-rotation inside fuzz() — no missed rotations.
///   • Result: a moving cloud around the real position, not a single point.
/// ====================================================================
class LocationFuzzer {
  static const double _minBaseMeters = 250.0;
  static const double _maxBaseMeters = 900.0;
  static const double _jitterMeters = 40.0;
  static const double _earthRadius = 6378137.0;

  final math.Random _random;
  double _bearingRad = 0.0;
  double _phase1 = 0.0;
  double _phase2 = 0.0;
  DateTime? _lastRotation;
  DateTime? _lastFuzzTime;
  double? _lastFuzzLat;
  double? _lastFuzzLon;

  // Параметры, которые можно крутить
  final Duration rotationInterval;
  final double maxSpeedMps; // ограничение «скорости» fuzzed-точки

  LocationFuzzer({
    int? seed,
    this.rotationInterval = const Duration(seconds: 45),
    this.maxSpeedMps = 25.0, // ~90 км/ч
  }) : _random = math.Random.secure(seed) {
    _bearingRad = _random.nextDouble() * 2 * math.pi;
    _phase1 = _random.nextDouble() * 2 * math.pi;
    _phase2 = _random.nextDouble() * 2 * math.pi;
  }

  void rotateNoise() {
    _bearingRad = _random.nextDouble() * 2 * math.pi;
    // Можно ещё чуть сдвигать фазы
    _phase1 += (_random.nextDouble() - 0.5) * 0.4;
    _phase2 += (_random.nextDouble() - 0.5) * 0.7;
    _lastRotation = DateTime.now();
  }

  List<double> fuzz(double realLat, double realLon) {
    final now = DateTime.now();
    final t = now.millisecondsSinceEpoch / 1000.0;

    // Более богатый drift (сумма двух синусов + случайная составляющая)
    final drift = 0.5 * (1.0 +
        0.6 * math.sin(2 * math.pi * t / 87.0 + _phase1) +
        0.4 * math.sin(2 * math.pi * t / 143.0 + _phase2));
    final baseMeters = _minBaseMeters +
        drift.clamp(0.0, 1.0) * (_maxBaseMeters - _minBaseMeters);

    // Более мягкий walk
    final walk = (_random.nextDouble() - 0.5) * 0.25; // ±~7°
    final bearing = _bearingRad + walk;

    final jitterMeters = (_random.nextDouble() - 0.5) * 2.0 * _jitterMeters;
    final totalMeters = (baseMeters + jitterMeters).clamp(150.0, 1100.0);

    final deltaLat = (totalMeters * math.cos(bearing)) / _earthRadius;
    final deltaLon = (totalMeters * math.sin(bearing)) /
        (_earthRadius * math.cos(realLat * math.pi / 180));

    double fuzzLat = realLat + (deltaLat * 180 / math.pi);
    double fuzzLon = realLon + (deltaLon * 180 / math.pi);

    // Ограничение скорости изменения fuzzed-точки
    if (_lastFuzzLat != null && _lastFuzzTime != null) {
      final dt = now.difference(_lastFuzzTime!).inMilliseconds / 1000.0;
      if (dt > 0.05) {
        final maxDist = maxSpeedMps * dt;
        final dist = _haversineMeters(_lastFuzzLat!, _lastFuzzLon!, fuzzLat, fuzzLon);
        if (dist > maxDist) {
          final ratio = maxDist / dist;
          fuzzLat = _lastFuzzLat! + (fuzzLat - _lastFuzzLat!) * ratio;
          fuzzLon = _lastFuzzLon! + (fuzzLon - _lastFuzzLon!) * ratio;
        }
      }
    }

    _lastFuzzLat = fuzzLat;
    _lastFuzzLon = fuzzLon;
    _lastFuzzTime = now;

    // Авто-ротация
    maybeRotate(rotationInterval);

    return [fuzzLat, fuzzLon];
  }

  bool maybeRotate(Duration interval) {
    if (_lastRotation == null ||
        nowDifference(_lastRotation!) >= interval) {
      rotateNoise();
      return true;
    }
    return false;
  }

  static Duration nowDifference(DateTime then) =>
      DateTime.now().difference(then);

  static double _haversineMeters(double lat1, double lon1, double lat2, double lon2) {
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLon = (lon2 - lon1) * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return _earthRadius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  double get bearingDegrees => _bearingRad * 180 / math.pi;
}

/// ====================================================================
/// Main UI
/// ====================================================================
class MainMixerScreen extends StatefulWidget {
  const MainMixerScreen({super.key});

  @override
  State<MainMixerScreen> createState() => _MainMixerScreenState();
}

class _MainMixerScreenState extends State<MainMixerScreen> {
  bool _isMaskingEnabled = false;

  double _realLat = 0.0;
  double _realLon = 0.0;
  double _outputLat = 0.0;
  double _outputLon = 0.0;

  final LocationFuzzer _fuzzer = LocationFuzzer(
    rotationInterval: const Duration(seconds: 45),
    maxSpeedMps: 25.0, // ~90 км/ч
  );

  StreamSubscription<Position>? _gpsStreamSubscription;

  @override
  void initState() {
    super.initState();
    _initGPS();
  }

  @override
  void dispose() {
    _gpsStreamSubscription?.cancel();
    super.dispose();
  }

  Future<void> _initGPS() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return;
    }
    if (permission == LocationPermission.deniedForever) return;

    _gpsStreamSubscription = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 2,
      ),
    ).listen((Position position) {
      setState(() {
        _realLat = position.latitude;
        _realLon = position.longitude;
      });
      _applyFuzzing();
    });
  }

  void _applyFuzzing() {
    if (!_isMaskingEnabled || _realLat == 0.0) {
      setState(() {
        _outputLat = _realLat;
        _outputLon = _realLon;
      });
      return;
    }

    final fuzzed = _fuzzer.fuzz(_realLat, _realLon);
    setState(() {
      _outputLat = fuzzed[0];
      _outputLon = fuzzed[1];
    });
  }

  void _toggleMasking(bool value) {
    setState(() {
      _isMaskingEnabled = value;
    });

    if (!_isMaskingEnabled) {
      _applyFuzzing();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '📍 MapNoLog Engine',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
        backgroundColor: const Color(0xFF16161A),
        elevation: 0,
      ),
      body: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: _isMaskingEnabled
                    ? const Color(0xFF0A2F24)
                    : const Color(0xFF261818),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: _isMaskingEnabled
                      ? const Color(0xFF1D9E75)
                      : const Color(0xFFD32F2F),
                  width: 1.5,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _isMaskingEnabled ? Icons.shield_rounded : Icons.gpp_bad_rounded,
                    color: _isMaskingEnabled
                        ? const Color(0xFF1D9E75)
                        : const Color(0xFFD32F2F),
                    size: 40,
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isMaskingEnabled ? 'PRIVACY ACTIVE' : 'TRACKING RISK',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: _isMaskingEnabled
                                ? const Color(0xFF1D9E75)
                                : const Color(0xFFD32F2F),
                          ),
                        ),
                        Text(
                          _isMaskingEnabled
                              ? 'Chaotic vector rotates every 45 s. Streaming fuzzed data to maps.'
                              : 'GPS sensors are streaming raw telemetry.',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 40),
            _buildCoordinateTile(
              'Real GPS (From Satellites)',
              _realLat,
              _realLon,
              _realLat == 0.0 ? Colors.orange : Colors.grey,
            ),
            const SizedBox(height: 15),
            _buildCoordinateTile(
              'Fuzzed Stream Output (to Map / Traffic Services)',
              _outputLat,
              _outputLon,
              _isMaskingEnabled ? const Color(0xFF1D9E75) : Colors.grey,
            ),
            if (_isMaskingEnabled) ...[
              const SizedBox(height: 10),
              Text(
                'Non-linear fuzzing active: chaotic vector + jitter + drift envelope.',
                style: const TextStyle(
                  color: Color(0xFF1D9E75),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
            const SizedBox(height: 50),
            Transform.scale(
              scale: 1.5,
              child: Switch(
                value: _isMaskingEnabled,
                activeColor: const Color(0xFF1D9E75),
                onChanged: _toggleMasking,
              ),
            ),
            const SizedBox(height: 15),
            const Text(
              'Toggle Dynamic Privacy Layer',
              style: TextStyle(fontSize: 16, color: Colors.white54),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCoordinateTile(
    String title,
    double lat,
    double lon,
    Color color,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: const Color(0xFF16161A),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            lat == 0.0 ? 'Waiting for GPS fix...' : 'Lat: ${lat.toStringAsFixed(6)} | Lon: ${lon.toStringAsFixed(6)}',
            style: const TextStyle(
              fontSize: 15,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
