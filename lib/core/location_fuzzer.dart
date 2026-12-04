import 'dart:math' as math;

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
