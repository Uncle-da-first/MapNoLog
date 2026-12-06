import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:map_no_log/core/location_fuzzer.dart';

/// Тесты движка приватности. Проверяют именно свойства защиты, а не
/// конкретные числа: фаззер рандомизирован, поэтому утверждения —
/// статистические, с детерминированным seed.
double haversine(double lat1, double lon1, double lat2, double lon2) {
  const r = 6378137.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLon = (lon2 - lon1) * math.pi / 180;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

void main() {
  const realLat = 55.7558;
  const realLon = 37.6173;

  group('offset envelope', () {
    test('stays inside the advertised 150–1100 m band', () {
      final f = LocationFuzzer(seed: 1);
      for (var i = 0; i < 500; i++) {
        final s = f.next(realLat, realLon, realSpeedMps: 5.0);
        final d = haversine(realLat, realLon, s.latitude, s.longitude);
        expect(d, greaterThanOrEqualTo(100.0),
            reason: 'offset collapsed to the real position');
        expect(d, lessThanOrEqualTo(1200.0),
            reason: 'offset far outside the band');
      }
    });

    test('reports realistic accuracy, not a perfect fix', () {
      final f = LocationFuzzer(seed: 2);
      for (var i = 0; i < 200; i++) {
        final s = f.next(realLat, realLon, realSpeedMps: 5.0);
        expect(s.accuracy, inInclusiveRange(8.0, 25.0));
      }
    });
  });

  group('averaging attack', () {
    test('one hour of samples does not converge on the real fix', () {
      for (final seed in [3, 4, 5]) {
        final f = LocationFuzzer(seed: seed);
        var sumLat = 0.0, sumLon = 0.0;
        const n = 1800;
        for (var i = 0; i < n; i++) {
          final s = f.next(realLat, realLon, realSpeedMps: 5.0);
          sumLat += s.latitude;
          sumLon += s.longitude;
        }
        final err = haversine(realLat, realLon, sumLat / n, sumLon / n);
        expect(err, greaterThan(150.0),
            reason: 'mean of fuzzed points leaked the real position '
                '(seed $seed, error ${err.toStringAsFixed(1)} m)');
      }
    });
  });

  group('kinematic metadata', () {
    test('heading is derived from the fuzzed track, not copied from GPS', () {
      final f = LocationFuzzer(seed: 6);
      var north = 0;
      var t = DateTime.utc(2026, 1, 1, 12);
      for (var i = 0; i < 400; i++) {
        // Пользователь едет строго на север, реальный heading = 0°.
        final s = f.next(realLat + i * 0.0001, realLon,
            realSpeedMps: 11.0, at: t);
        if (s.headingDeg > 20 && s.headingDeg < 340) north++;
        t = t.add(const Duration(seconds: 1));
      }
      expect(north, greaterThan(20),
          reason: 'reported heading followed the real one — motion leak');
    });

    test('reported speed never exceeds the step cap', () {
      final f = LocationFuzzer(seed: 7);
      for (var i = 0; i < 300; i++) {
        final s = f.next(realLat + i * 0.0002, realLon, realSpeedMps: 25.0);
        expect(s.speedMps, lessThanOrEqualTo(25.0));
      }
    });
  });

  group('stationary freeze', () {
    test('known zero speed freezes the offset', () {
      final f = LocationFuzzer(seed: 10);
      var t = DateTime.utc(2026, 1, 1, 12);
      // Разгон до «стоянки», чтобы freeze сработал после 10 с.
      for (var i = 0; i < 15; i++) {
        f.next(realLat, realLon, realSpeedMps: 0.0, at: t);
        t = t.add(const Duration(seconds: 1));
      }
      final frozen = f.next(realLat, realLon, realSpeedMps: 0.0, at: t);
      expect(frozen.isFrozen, isTrue);
    });

    test('unknown speed (-1) is not treated as standing still', () {
      // geolocator отдаёт -1.0, когда платформа не умеет измерять скорость.
      // Если считать это «стоянкой», оффсет замирает на ходу и карта
      // показывает пешехода на месте.
      final f = LocationFuzzer(seed: 11);
      var t = DateTime.utc(2026, 1, 1, 12);
      for (var i = 0; i < 15; i++) {
        f.next(realLat + i * 0.0002, realLon, realSpeedMps: -1.0, at: t);
        t = t.add(const Duration(seconds: 1));
      }
      final s = f.next(realLat, realLon, realSpeedMps: -1.0, at: t);
      expect(s.isFrozen, isFalse,
          reason: 'unknown speed was mistaken for a stationary user');
    });
  });

  group('teleport protection', () {
    test('no step larger than the cap per second', () {
      final f = LocationFuzzer(seed: 8);
      var t = DateTime.utc(2026, 1, 1, 12);
      FuzzSample? prev;
      for (var i = 0; i < 200; i++) {
        final s = f.next(realLat + i * 0.0002, realLon,
            realSpeedMps: 25.0, at: t);
        if (prev != null) {
          final step =
              haversine(prev.latitude, prev.longitude, s.latitude, s.longitude);
          expect(step, lessThanOrEqualTo(26.0));
        }
        prev = s;
        t = t.add(const Duration(seconds: 1));
      }
    });

    test('long gap does not grant an unlimited jump budget', () {
      final f = LocationFuzzer(seed: 9);
      final t = DateTime.utc(2026, 1, 1, 12);
      final a = f.next(realLat, realLon, realSpeedMps: 10.0, at: t);
      final b = f.next(realLat, realLon,
          realSpeedMps: 10.0, at: t.add(const Duration(seconds: 30)));
      final jump = haversine(a.latitude, a.longitude, b.latitude, b.longitude);
      expect(jump, lessThanOrEqualTo(130.0),
          reason: '30 s gap produced a ${jump.toStringAsFixed(0)} m teleport');
    });
  });
}