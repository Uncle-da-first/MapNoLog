import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'core/location_stream_manager.dart';
import 'core/mock_location_channel.dart';

/// --------------------------------------------------------------------
/// MapNoLog — Privacy layer for map apps.
/// --------------------------------------------------------------------
/// Core idea (MVP):
///   • Show the user their REAL position on screen (so navigation stays usable).
///   • Feed map/traffic services a FUZZED position via Mock Location Provider.
///   • Traffic/jam data stays real because it's requested for the fuzzed zone.
///   • Nothing leaves the device — no server, no account, no telemetry.
///   • Apinex gateway is NOT used in the critical data path (on-device only).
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
/// Main UI
/// ====================================================================
class MainMixerScreen extends StatefulWidget {
  const MainMixerScreen({super.key});

  @override
  State<MainMixerScreen> createState() => _MainMixerScreenState();
}

class _MainMixerScreenState extends State<MainMixerScreen>
    with WidgetsBindingObserver {
  final LocationStreamManager _stream = LocationStreamManager();

  StreamSubscription<Position>? _realSub;
  StreamSubscription<Position>? _fuzzedSub;

  double _realLat = 0.0;
  double _realLon = 0.0;
  double _outputLat = 0.0;
  double _outputLon = 0.0;

  bool _mockLocationOk = false;
  bool _mockChecked = false;
  LocationStreamStatus _status = LocationStreamStatus.idle;
  String? _lastMockError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkMockLocation();
    _startStream();
  }

  /// Пользователь вернулся из настроек: разрешение могли выдать, а GPS —
  /// включить. Без этого приложение навсегда оставалось бы с мёртвым потоком.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _status != LocationStreamStatus.running) {
      _retryStream();
    }
  }

  Future<void> _checkMockLocation() async {
    final ok = await MockLocationChannel.isMockLocationEnabled();
    if (!mounted) return;
    setState(() {
      _mockLocationOk = ok;
      _mockChecked = true;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _realSub?.cancel();
    _fuzzedSub?.cancel();
    // Снимаем mock при выходе, чтобы система не осталась на «замороженной»
    // точке после закрытия приложения.
    MockLocationChannel.stopMockLocation();
    _stream.pause();
    super.dispose();
  }

  Future<void> _retryStream() async {
    _checkMockLocation();
    _stream.pause();
    if (mounted) setState(() => _status = LocationStreamStatus.idle);
    await _startStream();
  }

  Future<void> _startStream() async {
    // Повторный запуск не должен плодить подписки.
    await _realSub?.cancel();
    await _fuzzedSub?.cancel();
    _realSub = null;
    _fuzzedSub = null;

    final status = await _stream.start(
      accuracy: LocationAccuracy.high,
      distanceFilterMeters: 2,
      onFuzzedPosition: (Position pos) async {
        if (!_stream.isMaskingEnabled) return;
        final ok = await MockLocationChannel.setMockLocation(
          pos.latitude,
          pos.longitude,
          speedMps: pos.speed,
          headingDeg: pos.heading,
          accuracy: pos.accuracy,
        );
        if (!ok && mounted) {
          setState(() => _lastMockError =
              'Не удалось подменить координаты. Проверьте, что MapNoLog выбран '
              'как приложение для фиктивных местоположений.');
        }
      },
    );

    if (!mounted) return;
    setState(() => _status = status);

    // Подписки сохраняем, чтобы отменить в dispose — иначе setState
    // вызывается на мёртвом виджете.
    _realSub = _stream.streamRealPosition.listen((pos) {
      if (!mounted) return;
      setState(() {
        _realLat = pos.latitude;
        _realLon = pos.longitude;
      });
    });

    _fuzzedSub = _stream.streamFuzzedPosition.listen((pos) {
      if (!mounted) return;
      setState(() {
        _outputLat = pos.latitude;
        _outputLon = pos.longitude;
      });
    });
  }

  void _toggleMasking(bool value) {
    setState(() {
      _stream.setMasking(value);
      _lastMockError = null;
    });
    if (!value) {
      // Сразу снимаем mock, не дожидаясь следующего GPS-фикса
      MockLocationChannel.stopMockLocation();
    } else if (!_mockLocationOk) {
      // Повторно проверяем: возможно, пользователь уже выбрал приложение
      _checkMockLocation();
    }
  }

  String _statusMessage() {
    switch (_status) {
      case LocationStreamStatus.serviceDisabled:
        return 'Геолокация выключена в системе. Включите GPS, чтобы увидеть координаты.';
      case LocationStreamStatus.permissionDenied:
        return 'Нет разрешения на геолокацию. Разрешите приложению доступ к местоположению.';
      case LocationStreamStatus.permissionDeniedForever:
        return 'Разрешение отклонено навсегда. Откройте настройки приложения → Разрешения → Местоположение.';
      case LocationStreamStatus.error:
        return 'Поток геолокации упал с ошибкой платформы. Нажмите «Повторить».';
      case LocationStreamStatus.running:
      case LocationStreamStatus.idle:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusMessage = _statusMessage();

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
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: _stream.isMaskingEnabled
                    ? const Color(0xFF0A2F24)
                    : const Color(0xFF261818),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: _stream.isMaskingEnabled
                      ? const Color(0xFF1D9E75)
                      : const Color(0xFFD32F2F),
                  width: 1.5,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _stream.isMaskingEnabled
                        ? Icons.shield_rounded
                        : Icons.gpp_bad_rounded,
                    color: _stream.isMaskingEnabled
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
                          _stream.isMaskingEnabled
                              ? 'PRIVACY ACTIVE'
                              : 'TRACKING RISK',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: _stream.isMaskingEnabled
                                ? const Color(0xFF1D9E75)
                                : const Color(0xFFD32F2F),
                          ),
                        ),
                        Text(
                          _stream.isMaskingEnabled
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
            const SizedBox(height: 24),
            if (statusMessage.isNotEmpty) ...[
              _banner(
                statusMessage,
                color: const Color(0xFF3E2723),
                borderColor: Colors.orangeAccent,
                textColor: Colors.orangeAccent,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _retryStream,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Повторить'),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (_mockChecked && !_mockLocationOk) ...[
              _banner(
                '⚠️ Mock Location не выбран.\n'
                'Настройки → Для разработчиков → '
                'Выберите приложение для фиктивных местоположений → MapNoLog',
                color: const Color(0xFF3E2723),
                borderColor: Colors.orangeAccent,
                textColor: Colors.orangeAccent,
              ),
              const SizedBox(height: 16),
            ],
            if (_lastMockError != null) ...[
              _banner(
                _lastMockError!,
                color: const Color(0xFF2B1616),
                borderColor: const Color(0xFFD32F2F),
                textColor: const Color(0xFFEF9A9A),
              ),
              const SizedBox(height: 16),
            ],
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
              _stream.isMaskingEnabled ? const Color(0xFF1D9E75) : Colors.grey,
            ),
            if (_stream.isMaskingEnabled) ...[
              const SizedBox(height: 10),
              Text(
                _stream.isFrozen
                    ? 'Stationary — offset frozen. The fuzzed point stops drifting while you stand still.'
                    : 'Non-linear fuzzing active: chaotic vector + jitter + drift envelope.\n'
                        'Speed and heading are derived from the fuzzed track, not from real GPS.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFF1D9E75),
                  fontWeight: FontWeight.w500,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 40),
            Transform.scale(
              scale: 1.5,
              child: Switch(
                value: _stream.isMaskingEnabled,
                activeThumbColor: const Color(0xFF1D9E75),
                // Слой бессмыслен без живого GPS-потока: не даём включить
                // «защиту», которая молча ничего не делает.
                onChanged: _status == LocationStreamStatus.running
                    ? _toggleMasking
                    : null,
              ),
            ),
            const SizedBox(height: 15),
            const Text(
              'Toggle Dynamic Privacy Layer',
              style: TextStyle(fontSize: 16, color: Colors.white54),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _banner(
    String text, {
    required Color color,
    required Color borderColor,
    required Color textColor,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Text(
        text,
        style: TextStyle(color: textColor, fontSize: 13),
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
            style: TextStyle(
              fontSize: 12,
              color: color,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            lat == 0.0
                ? 'Waiting for GPS fix...'
                : 'Lat: ${lat.toStringAsFixed(6)} | Lon: ${lon.toStringAsFixed(6)}',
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