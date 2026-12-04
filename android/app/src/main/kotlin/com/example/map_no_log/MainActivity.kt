package com.example.map_no_log

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.example.map_no_log.mocklocation.MockLocationProvider

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Регистрируем наш нативный плагин для mock location
        flutterEngine.plugins.add(MockLocationProvider())
    }
}
