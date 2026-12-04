import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'location_fuzzer.dart';

/// --------------------------------------------------------------------
/// LocationStreamManager — центральный узел архитектуры MapNoLog.
///
/// Разделение потоков:
///   • Реальные GPS-координаты идут ТОЛЬКО на экран пользователя.
///   • Зашумлённые координаты идут в систему (через MockLocationProvider)
///     и далее в картографические приложения.
///   • Ничего не уходит на серверы — Apinex шлюз не задействован в
///     критическом пути данных (on-device only).
/// --------------------------------------------------------------------
class LocationStreamManager {
  static final LocationStreamManager _instance =
      LocationStreamManager._internal();
  factory LocationStreamManager() => _instance;
  LocationStreamManager._internal();

  final LocationFuzzer _fuzzer = LocationFuzzer(
    rotationInterval: const Duration(seconds: 45),
    maxSpeedMps: 25.0, // ~90 км/ч
  );

  StreamSubscription<Position>? _gpsSubscription;

  bool _isMaskingEnabled = false;

  /// Подписка на GPS-поток. Вызывается один раз при старте приложения.
  Future<void> start({
    required LocationAccuracy accuracy,
    required double distanceFilterMeters,
    required Function(Position fuzzed) onFuzzedPosition,
  }) async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return;
    }
    if (permission == LocationPermission.deniedForever) return;

    _gpsSubscription = Geolocator.getPositionStream(
      locationSettings: LocationSettings(
        accuracy: accuracy,
        distanceFilter: distanceFilterMeters,
      ),
    ).listen((Position position) {
      // Real всегда один раз — только на экран пользователя
      _streamRealPosition.add(position);

      if (_isMaskingEnabled) {
        final fuzzedCoords = _fuzzer.fuzz(position.latitude, position.longitude);
        final fuzzed = Position(
          latitude: fuzzedCoords[0],
          longitude: fuzzedCoords[1],
          timestamp: position.timestamp,
          accuracy: position.accuracy,
          altitude: position.altitude,
          altitudeAccuracy: position.altitudeAccuracy,
          heading: position.heading,
          headingAccuracy: position.headingAccuracy,
          speed: position.speed,
          speedAccuracy: position.speedAccuracy,
          floor: position.floor,
          isMocked: true,
        );
        _streamFuzzedPosition.add(fuzzed);
        onFuzzedPosition(fuzzed);
      } else {
        // Без masking — в систему уходит реальная позиция
        onFuzzedPosition(position);
      }
    });
  }

  /// Включить/выключить слой приватности.
  void setMasking(bool enabled) {
    _isMaskingEnabled = enabled;
    // Не закрываем контроллеры навсегда — просто переключаем флаг.
    // При выключении поток зашумлённых координат прекращается,
    // при включении — возобновляется автоматически в GPS listener.
  }

  bool get isMaskingEnabled => _isMaskingEnabled;

  /// Остановить поток (при выходе из приложения).
  void stop() {
    _gpsSubscription?.cancel();
    _streamRealPosition.close();
    _streamFuzzedPosition.close();
  }

  // Внутренние subject'ы
  final _streamRealPosition = StreamController<Position>.broadcast();
  final _streamFuzzedPosition = StreamController<Position>.broadcast();

  Stream get streamRealPosition => _streamRealPosition.stream;
  Stream get streamFuzzedPosition => _streamFuzzedPosition.stream;
}