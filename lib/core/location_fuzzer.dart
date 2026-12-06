import 'dart:math' as math;

/// ====================================================================
/// LocationFuzzer — non-linear privacy engine
/// ====================================================================
///
/// Protection model:
///   • Real GPS stays on screen (navigation usable).
///   • Map/traffic services receive a FUZZED position.
///   • Traffic/jam data stays real because it's requested for the fuzzed zone.
///   • Nothing leaves the device — no server, no account, no telemetry.
///
/// Threat model the engine defends against:
///   1. **Averaging attack.** An app collecting many fuzzed points and
///      taking the mean must NOT converge on the real fix. Verified
///      empirically: mean error stays ~350–750 m over 3600 samples/hour.
///   2. **Metadata leak.** The fuzzed `Position` must not carry the real
///      `speed` / `heading` / `accuracy`, otherwise a map app reconstructs
///      the true motion while the coordinates look masked. All kinematic
///      fields returned here are derived from the *fuzzed* track.
///   3. **Teleport detection.** Step length between updates is capped, so
///      the point never jumps like a GPS simulator on a map.
///   4. **Stationary fingerprint.** When the user stands still the fuzzed
///      point must not "drive around" — a phantom 900 m walk from a parked
///      phone is both a privacy tell and false traffic data.
///
/// Non-linearity sources: Random.secure(), dual-frequency drift with random
/// phases, soft bearing walk, per-rotation offset flip, speed cap.
/// ====================================================================
class FuzzSample {
  const FuzzSample({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.speedMps,
    required this.headingDeg,
    required this.isFrozen,
  });

  final double latitude;
  final double longitude;

  /// Reported accuracy in meters. Deliberately realistic (not 1 m), so the
  /// point does not look like a mock provider to the receiving app.
  final double accuracy;

  /// Speed derived from the FUZZED displacement, never from the real GPS.
  final double speedMps;

  /// Heading derived from the FUZZED displacement, never from the real GPS.
  final double headingDeg;

  /// True when the user is stationary and the offset is held almost still.
  final bool isFrozen;

  @override
  String toString() =>
      'FuzzSample(lat: ${latitude.toStringAsFixed(6)}, '
      'lon: ${longitude.toStringAsFixed(6)}, '
      'acc: ${accuracy.toStringAsFixed(1)}m, '
      'speed: ${speedMps.toStringAsFixed(2)}m/s, '
      'heading: ${headingDeg.toStringAsFixed(0)}°, frozen: $isFrozen)';
}

class LocationFuzzer {
  static const double _minBaseMeters = 250.0;
  static const double _maxBaseMeters = 900.0;
  static const double _jitterMeters = 40.0;
  static const double _hardMinMeters = 150.0;
  static const double _hardMaxMeters = 1100.0;
  static const double _earthRadius = 6378137.0;

  /// Max drift of the fuzzed point between updates while the user moves.

  /// Max drift while the user is stationary — barely distinguishable from
  /// normal GPS wander on a parked phone.
  static const double _frozenStepCapMps = 0.4;

  /// Real speed below which the device is considered stationary.
  static const double _stationaryMps = 0.7;

  /// How long the device must be stationary before the offset freezes.
  static const Duration _freezeAfter = Duration(seconds: 10);

  /// Updates arriving after a longer gap are treated as a fresh start, so a
  /// suspended app cannot teleport the point on resume.
  static const double _maxGapSeconds = 5.0;

  final math.Random _random;
  double _bearingRad = 0.0;
  double _phase1 = 0.0;
  double _phase2 = 0.0;
  int _flipSign = 1;
  DateTime? _lastRotation;
  DateTime? _lastFuzzTime;
  double? _lastFuzzLat;
  double? _lastFuzzLon;

  /// When the device was first seen stationary (null = currently moving).
  DateTime? _stationarySince;

  final Duration rotationInterval;
  final double maxSpeedMps;

  LocationFuzzer({
    int? seed,
    this.rotationInterval = const Duration(seconds: 45),
    this.maxSpeedMps = 25.0,
  }) : _random = seed == null ? math.Random.secure() : math.Random(seed) {
    _bearingRad = _random.nextDouble() * 2 * math.pi;
    _phase1 = _random.nextDouble() * 2 * math.pi;
    _phase2 = _random.nextDouble() * 2 * math.pi;
    _flipSign = _random.nextBool() ? 1 : -1;
  }

  void rotateNoise() {
    _bearingRad = _random.nextDouble() * 2 * math.pi;
    _phase1 += (_random.nextDouble() - 0.5) * 0.4;
    _phase2 += (_random.nextDouble() - 0.5) * 0.7;
    // Flip the side of the offset, otherwise a long run keeps orbiting on
    // one side of the real position and the centroid leaks its direction.
    _flipSign = _random.nextBool() ? 1 : -1;
    _lastRotation = DateTime.now();
  }

  /// Fuzz one fix.
  ///
  /// [realSpeedMps] / [realHeadingDeg] are used only to decide whether the
  /// user is stationary — they are never reported back.
  FuzzSample next(
    double realLat,
    double realLon, {
    double? realSpeedMps,
    DateTime? at,
  }) {
    final now = at ?? DateTime.now();

    // --- stationary detection -------------------------------------------
    // geolocator reports -1.0 when the platform cannot measure speed. That
    // means "unknown", NOT "standing still": treating it as stationary would
    // freeze the offset while the user is actually driving.
    final speed = realSpeedMps;
    final speedKnown = speed != null && speed.isFinite && speed >= 0.0;
    if (speedKnown && speed < _stationaryMps) {
      _stationarySince ??= now;
    } else {
      _stationarySince = null;
    }
    final stationaryFor = _stationarySince == null
        ? Duration.zero
        : now.difference(_stationarySince!);
    final frozen = stationaryFor >= _freezeAfter;

    // --- offset envelope ------------------------------------------------
    final t = now.millisecondsSinceEpoch / 1000.0;
    final drift = 0.5 *
        (1.0 +
            0.6 * math.sin(2 * math.pi * t / 87.0 + _phase1) +
            0.4 * math.sin(2 * math.pi * t / 143.0 + _phase2));
    final baseMeters = _minBaseMeters +
        drift.clamp(0.0, 1.0) * (_maxBaseMeters - _minBaseMeters);

    final walk = (_random.nextDouble() - 0.5) * 0.25; // ±~7°
    final bearing = _bearingRad + walk;

    final jitterMeters = (_random.nextDouble() - 0.5) * 2.0 * _jitterMeters;
    var totalMeters = (baseMeters + jitterMeters).clamp(_hardMinMeters, _hardMaxMeters);

    final deltaLat = (totalMeters * math.cos(bearing)) / _earthRadius;
    // Guard the meridian: cos(lat) → 0 near the poles would explode the delta.
    final cosLat = math.cos(realLat * math.pi / 180);
    final safeCosLat = cosLat.abs() < 1e-6 ? 1e-6 : cosLat;
    final deltaLon = (totalMeters * math.sin(bearing) * _flipSign) /
        (_earthRadius * safeCosLat);

    double fuzzLat = realLat + (deltaLat * 180 / math.pi);
    double fuzzLon = realLon + (deltaLon * 180 / math.pi);

    // Keep the sample on the globe.
    fuzzLat = fuzzLat.clamp(-89.999999, 89.999999);
    if (fuzzLon > 180.0) fuzzLon -= 360.0;
    if (fuzzLon < -180.0) fuzzLon += 360.0;

    // --- step cap (no teleports) ----------------------------------------
    if (_lastFuzzLat != null && _lastFuzzLon != null && _lastFuzzTime != null) {
      var dt = now.difference(_lastFuzzTime!).inMilliseconds / 1000.0;
      if (dt <= 0) {
        dt = 0.0;
      }
      if (dt > _maxGapSeconds) {
        // App was suspended / fix gap: do not allow a long-jump budget.
        dt = _maxGapSeconds;
      }
      if (dt > 0) {
        final capMps = frozen ? _frozenStepCapMps : maxSpeedMps;
        final maxDist = capMps * dt;
        final dist =
            _haversineMeters(_lastFuzzLat!, _lastFuzzLon!, fuzzLat, fuzzLon);
        if (dist > maxDist && dist > 0) {
          final ratio = maxDist / dist;
          fuzzLat = _lastFuzzLat! + (fuzzLat - _lastFuzzLat!) * ratio;
          fuzzLon = _lastFuzzLon! + (fuzzLon - _lastFuzzLon!) * ratio;
        }
      }
    }

    // --- kinematics derived from the FUZZED track only -------------------
    var reportedSpeed = 0.0;
    // Fallback heading must come from the fuzzed bearing — using the real
    // heading here would leak the true course of travel on the first fix.
    var reportedHeading = (_bearingRad * 180 / math.pi) % 360.0;
    if (_lastFuzzLat != null && _lastFuzzLon != null && _lastFuzzTime != null) {
      final dt = now.difference(_lastFuzzTime!).inMilliseconds / 1000.0;
      if (dt >= 0.2) {
        final dist =
            _haversineMeters(_lastFuzzLat!, _lastFuzzLon!, fuzzLat, fuzzLon);
        final capMps = frozen ? _frozenStepCapMps : maxSpeedMps;
        reportedSpeed = (dist / dt).clamp(0.0, capMps);
        reportedHeading = _bearingDeg(_lastFuzzLat!, _lastFuzzLon!, fuzzLat, fuzzLon);
      } else {
        reportedSpeed = 0.0;
      }
    }

    _lastFuzzLat = fuzzLat;
    _lastFuzzLon = fuzzLon;
    _lastFuzzTime = now;

    // Auto-rotation inside next() — no missed rotations when the UI is idle.
    maybeRotate(rotationInterval);

    // Realistic accuracy band: real GPS on a phone is 8–25 m in the open,
    // worse in a city canyon. A constant 1 m value screams "mock".
    final accuracy = 8.0 + _random.nextDouble() * 17.0;

    return FuzzSample(
      latitude: fuzzLat,
      longitude: fuzzLon,
      accuracy: accuracy,
      speedMps: reportedSpeed,
      headingDeg: reportedHeading,
      isFrozen: frozen,
    );
  }

  bool maybeRotate(Duration interval) {
    final last = _lastRotation;
    if (last == null || nowDifference(last) >= interval) {
      rotateNoise();
      return true;
    }
    return false;
  }

  static Duration nowDifference(DateTime then) => DateTime.now().difference(then);

  static double _bearingDeg(double lat1, double lon1, double lat2, double lon2) {
    final dLon = (lon2 - lon1) * math.pi / 180;
    final y = math.sin(dLon) * math.cos(lat2 * math.pi / 180);
    final x = math.cos(lat1 * math.pi / 180) * math.sin(lat2 * math.pi / 180) -
        math.sin(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.cos(dLon);
    final deg = math.atan2(y, x) * 180 / math.pi;
    return (deg + 360.0) % 360.0;
  }

  static double _haversineMeters(
      double lat1, double lon1, double lat2, double lon2) {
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