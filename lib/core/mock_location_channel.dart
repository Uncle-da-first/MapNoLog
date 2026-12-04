import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// --------------------------------------------------------------------
/// MockLocationChannel — мост между Flutter и нативным Android-кодом.
///
/// Передаёт зашумлённые координаты в систему, чтобы картографические
/// приложения (Google Maps, Apple Maps, Waze) получали их вместо
/// реальных. Реализация на стороне Android в
/// android/app/src/main/kotlin/com/mapnolog/app/mocklocation/
/// --------------------------------------------------------------------
class MockLocationChannel {
  static const MethodChannel _channel = MethodChannel('mapnolog/mocklocation');

  /// Установить зашумлённое местоположение в системе Android.
  /// Возвращает true при успехе.
  static Future<bool> setMockLocation(double latitude, double longitude) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'setMockLocation',
        {'latitude': latitude, 'longitude': longitude},
      );
      return result == true;
    } on PlatformException catch (e) {
      debugPrint('MockLocationChannel error: ${e.message}');
      return false;
    } catch (e) {
      debugPrint('MockLocationChannel unexpected error: $e');
      return false;
    }
  }

  /// Остановить mock location (вернуть реальные координаты в систему).
  static Future<bool> stopMockLocation() async {
    try {
      final result = await _channel.invokeMethod<bool>('stopMockLocation');
      return result == true;
    } on PlatformException catch (e) {
      debugPrint('MockLocationChannel stop error: ${e.message}');
      return false;
    } catch (e) {
      debugPrint('MockLocationChannel stop unexpected error: $e');
      return false;
    }
  }

  /// Проверить, включены ли Mock Locations и выбрано ли наше приложение.
  static Future<bool> isMockLocationEnabled() async {
    try {
      final result = await _channel.invokeMethod<bool>('isMockLocationEnabled');
      return result == true;
    } on PlatformException catch (e) {
      debugPrint('MockLocationChannel isMockLocationEnabled error: ${e.message}');
      return false;
    } catch (e) {
      debugPrint('MockLocationChannel isMockLocationEnabled unexpected error: $e');
      return false;
    }
  }
}
