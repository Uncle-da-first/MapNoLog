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

class _MainMixerScreenState extends State<MainMixerScreen> {
  final LocationStreamManager _stream = LocationStreamManager();

  double _realLat = 0.0;
  double _realLon = 0.0;
  double _outputLat = 0.0;
  double _outputLon = 0.0;

  bool _mockLocationOk = false;

  @override
  void initState() {
    super.initState();
    _checkMockLocation();
    _startStream();
  }

  Future<void> _checkMockLocation() async {
    final ok = await MockLocationChannel.isMockLocationEnabled();
    if (mounted) {
      setState(() => _mockLocationOk = ok);
    }
  }

  @override
  void dispose() {
    _stream.stop();
    super.dispose();
  }

  Future<void> _startStream() async {
    await _stream.start(
      accuracy: LocationAccuracy.high,
      distanceFilterMeters: 2.0,
      onFuzzedPosition: (Position pos) {
        if (_stream.isMaskingEnabled) {
          // В систему уходит только зашумлённая позиция
          MockLocationChannel.setMockLocation(pos.latitude, pos.longitude);
        } else {
          // Слой выключен — снимаем mock, система возвращается к реальному GPS
          MockLocationChannel.stopMockLocation();
        }
      },
    );

    _stream.streamRealPosition.listen((pos) {
      if (mounted) {
        setState(() {
          _realLat = pos.latitude;
          _realLon = pos.longitude;
        });
      }
    });

    _stream.streamFuzzedPosition.listen((pos) {
      if (mounted) {
        setState(() {
          _outputLat = pos.latitude;
          _outputLon = pos.longitude;
        });
      }
    });
  }

  void _toggleMasking(bool value) {
    setState(() {
      _stream.setMasking(value);
    });
    if (!value) {
      // Сразу снимаем mock, не дожидаясь следующего GPS-фикса
      MockLocationChannel.stopMockLocation();
    } else if (!_mockLocationOk) {
      // Повторно проверяем: возможно, пользователь уже выбрал приложение
      _checkMockLocation();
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
                    _stream.isMaskingEnabled ? Icons.shield_rounded : Icons.gpp_bad_rounded,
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
                          _stream.isMaskingEnabled ? 'PRIVACY ACTIVE' : 'TRACKING RISK',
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
            const SizedBox(height: 40),
            if (!_mockLocationOk) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF3E2723),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.orangeAccent),
                ),
                child: const Text(
                  '⚠️ Mock Location не выбран.\n'
                  'Настройки → Для разработчиков → '
                  'Выберите приложение для фиктивных местоположений → MapNoLog',
                  style: TextStyle(color: Colors.orangeAccent, fontSize: 13),
                ),
              ),
              const SizedBox(height: 20),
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
                value: _stream.isMaskingEnabled,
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
