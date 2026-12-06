import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'location_fuzzer.dart';

/// Состояние запуска GPS-потока, чтобы UI мог показать причину простоя
/// вместо молчаливого «Waiting for GPS fix...».
enum LocationStreamStatus {
  /// Поток активен, координаты приходят.
  running,

  /// Служба геолокации выключена в системе.
  serviceDisabled,

  /// Пользователь отклонил разрешение.
  permissionDenied,

  /// Разрешение отклонено навсегда — нужны настройки.
  permissionDeniedForever,

  /// Ещё не запускались.
  idle,
}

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
  LocationStreamStatus _status = LocationStreamStatus.idle;

  // Контроллеры создаются один раз и НЕ закрываются при остановке потока:
  // иначе после выхода из фона поток нельзя переиспользовать.
  final _streamRealPosition = StreamController<Position>.broadcast();
  final _streamFuzzedPosition = StreamController<Position>.broadcast();

  bool _started = false;

  /// Подписка на GPS-поток. Возвращает статус, чтобы UI показал причину,
  /// если координаты не приходят.
  Future<LocationStreamStatus> start({
    required LocationAccuracy accuracy,
    required int distanceFilterMeters,
    required Function(Position fuzzed) onFuzzedPosition,
  }) async {
    if (_started) return _status;

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      _status = LocationStreamStatus.serviceDisabled;
      return _status;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      _status = LocationStreamStatus.permissionDenied;
      return _status;
    }
    if (permission == LocationPermission.deniedForever) {
      _status = LocationStreamStatus.permissionDeniedForever;
      return _status;
    }

    _gpsSubscription = Geolocator.getPositionStream(
      locationSettings: LocationSettings(
        accuracy: accuracy,
        distanceFilter: distanceFilterMeters,
      ),
    ).listen(
      (Position position) {
        // Real всегда один раз — только на экран пользователя.
        _streamRealPosition.add(position);

        if (!_isMaskingEnabled) {
          // Слой выключен: в систему не отправляем ничего, mock снят
          // на стороне UI через stopMockLocation().
          return;
        }

        // Метаданные (speed/heading/accuracy) пересчитываются от fuzzed-трека:
        // реальные значения не должны покидать устройство даже внутри Position.
        final sample = _fuzzer.next(
          position.latitude,
          position.longitude,
          realSpeedMps: position.speed,
        );

        final fuzzed = Position(
          latitude: sample.latitude,
          longitude: sample.longitude,
          timestamp: position.timestamp,
          accuracy: sample.accuracy,
          altitude: position.altitude,
          altitudeAccuracy: position.altitudeAccuracy,
          heading: sample.headingDeg,
          headingAccuracy: 10.0,
          speed: sample.speedMps,
          speedAccuracy: 1.0,
          floor: position.floor,
          isMocked: true,
        );

        _streamFuzzedPosition.add(fuzzed);
        onFuzzedPosition(fuzzed);
      },
      onError: (Object error, StackTrace stack) {
        debugPrint('GPS stream error: $error');
        _status = LocationStreamStatus.serviceDisabled;
      },
      cancelOnError: false,
    );

    _started = true;
    _status = LocationStreamStatus.running;
    return _status;
  }

  /// Включить/выключить слой приватности.
  void setMasking(bool enabled) {
    _isMaskingEnabled = enabled;
    // Не закрываем контроллеры навсегда — просто переключаем флаг.
    // При выключении поток зашумлённых координат прекращается,
    // при включении — возобновляется автоматически в GPS listener.
  }

  bool get isMaskingEnabled => _isMaskingEnabled;

  LocationStreamStatus get status => _status;

  /// Остановить GPS-поток, не ломая стримы (можно запустить снова).
  void pause() {
    _gpsSubscription?.cancel();
    _gpsSubscription = null;
    _started = false;
    _status = LocationStreamStatus.idle;
  }

  /// Полностью освободить ресурсы при выходе из приложения.
  Future<void> dispose() async {
    await _gpsSubscription?.cancel();
    _gpsSubscription = null;
    _started = false;
    await _streamRealPosition.close();
    await _streamFuzzedPosition.close();
  }

  Stream<Position> get streamRealPosition => _streamRealPosition.stream;
  Stream<Position> get streamFuzzedPosition => _streamFuzzedPosition.stream;
}