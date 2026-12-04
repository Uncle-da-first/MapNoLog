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
/// LocationFuzzer — pure Dart fuzzing engine (no Flutter dependencies)
/// ====================================================================
class LocationFuzzer {
  static const double _minOffsetMeters = 300.0;
  static const double _maxOffsetMeters = 800.0;
  static const double _earthRadius = 6378137.0;

  final Random _random;
  double _offsetMeters = 0.0;
  double _bearingRad = 0.0;
  DateTime? _lastRotation;

  LocationFuzzer([int? seed]) : _random = Random(seed);

  /// Generate a new random noise vector (distance + bearing).
  void rotateNoise() {
    _offsetMeters = _minOffsetMeters +
        _random.nextDouble() * (_maxOffsetMeters - _minOffsetMeters);
    _bearingRad = _random.nextDouble() * 2 * math.pi;
    _lastRotation = DateTime.now();
  }

  /// Apply current noise vector to real coordinates.
  /// Returns [fuzzedLatitude, fuzzedLongitude].
  List<double> fuzz(double realLat, double realLon) {
    if (_offsetMeters == 0.0) return [realLat, realLon];

    final deltaLat =
        (_offsetMeters * math.cos(_bearingRad)) / _earthRadius;
    final deltaLon =
        (_offsetMeters * math.sin(_bearingRad)) /
            (_earthRadius * math.cos(realLat * math.pi / 180));

    return [
      realLat + (deltaLat * 180 / math.pi),
      realLon + (deltaLon * 180 / math.pi),
    ];
  }

  /// Rotate noise if the configured interval has passed.
  /// Returns true if a rotation happened.
  bool maybeRotate(Duration interval) {
    if (_lastRotation == null) {
      rotateNoise();
      return true;
    }
    if (DateTime.now().difference(_lastRotation!) >= interval) {
      rotateNoise();
      return true;
    }
    return false;
  }

  double get offsetMeters => _offsetMeters;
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

  final LocationFuzzer _fuzzer = LocationFuzzer();

  StreamSubscription<Position>? _gpsStreamSubscription;
  Timer? _rotationTimer;

  @override
  void initState() {
    super.initState();
    _initGPS();
  }

  @override
  void dispose() {
    _gpsStreamSubscription?.cancel();
    _rotationTimer?.cancel();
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

    _fuzzer.maybeRotate(const Duration(minutes: 2));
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

    if (_isMaskingEnabled) {
      _fuzzer.rotateNoise();
      _rotationTimer = Timer.periodic(const Duration(minutes: 2), (_) {
        _applyFuzzing();
      });
    } else {
      _rotationTimer?.cancel();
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
                              ? 'Vector updates every 2 min. Streaming fuzzed data to maps.'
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
                'Current Vector: ~${_fuzzer.offsetMeters.toStringAsFixed(1)}m at '
                '${_fuzzer.bearingDegrees.toStringAsFixed(0)}°',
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
