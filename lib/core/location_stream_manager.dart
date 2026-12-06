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

  /// Поток упал с ошибкой платформы (не путать с выключенной службой).
  error,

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

  /// true, когда пользователь стоит на месте и оффсет заморожен
  /// (fuzzed-точка перестала дрейфовать). UI показывает это состояние.
  bool _isFrozen = false;
  bool get isFrozen => _isFrozen;

  // Контроллеры создаются один раз и НЕ закрываются при остановке потока:
  // иначе после выхода из фона поток нельзя переиспользовать.
  final _streamRealPosition = StreamController<Position>.broadcast();
  final _streamFuzzedPosition = StreamController<Position>.broadcast();
  final _streamStatus = StreamController<LocationStreamStatus>.broadcast();

  /// Изменения статуса (GPS выключили, разрешение отозвали) — UI слушает,
  /// чтобы показать причину и кнопку повтора.
  Stream<LocationStreamStatus> get statusStream => _streamStatus.stream;

  void _setStatus(LocationStreamStatus next) {
    _status = next;
    if (!_streamStatus.isClosed) _streamStatus.add(next);
  }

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
      _setStatus(LocationStreamStatus.serviceDisabled);
      return _status;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      _setStatus(LocationStreamStatus.permissionDenied);
      return _status;
    }
    if (permission == LocationPermission.deniedForever) {
      _setStatus(LocationStreamStatus.permissionDeniedForever);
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
          // Вертикаль не зашумить осмысленно: истинные altitude/floor
          // ("47 м над морем, 3-й этаж") сужают здание даже при сдвинутых
          // по горизонтали координатах. Отдаём «неизвестно».
          altitude: 0.0,
          altitudeAccuracy: 0.0,
          heading: sample.headingDeg,
          headingAccuracy: 10.0,
          speed: sample.speedMps,
          speedAccuracy: 1.0,
          floor: null,
          isMocked: true,
        );

        _isFrozen = sample.isFrozen;
        _streamFuzzedPosition.add(fuzzed);
        onFuzzedPosition(fuzzed);
      },
      onError: (Object error, StackTrace stack) {
        debugPrint('GPS stream error: $error');
        // Ошибка потока ≠ «служба выключена»: не подменяем причину,
        // чтобы UI не отправлял пользователя в настройки зря.
        _setStatus(LocationStreamStatus.error);
      },
      cancelOnError: false,
    );

    _started = true;
    _setStatus(LocationStreamStatus.running);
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
    _setStatus(LocationStreamStatus.idle);
  }

  /// Полностью освободить ресурсы при выходе из приложения.
  Future<void> dispose() async {
    await _gpsSubscription?.cancel();
    _gpsSubscription = null;
    _started = false;
    await _streamRealPosition.close();
    await _streamFuzzedPosition.close();
    await _streamStatus.close();
  }

  Stream<Position> get streamRealPosition => _streamRealPosition.stream;
  Stream<Position> get streamFuzzedPosition => _streamFuzzedPosition.stream;
}