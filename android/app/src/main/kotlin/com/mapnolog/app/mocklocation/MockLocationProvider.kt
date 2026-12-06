package com.mapnolog.app.mocklocation

import android.content.Context
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * MockLocationProvider — нативная часть MapNoLog для Android.
 *
 * Подменяет координаты в системе, чтобы картографические приложения
 * получали зашумлённое местоположение вместо реального.
 *
 * Требования:
 *   • android.permission.ACCESS_FINE_LOCATION
 *   • На устройстве приложение выбрано как источник фиктивных местоположений
 *     (Настройки → Для разработчиков → Приложение для фиктивного определения места)
 *
 * Важно: эта permission-level проверка намеренно НЕ полагается на
 * Settings.Secure.ALLOW_MOCK_LOCATION (устарел с API 23 и на большинстве
 * устройств всегда 0). Достаточным условием является выбор нашего пакета
 * в MOCK_LOCATION_APP; реальная проверка прав происходит в момент
 * setTestProviderLocation, и его SecurityException отдаётся наверх как false.
 */
class MockLocationProvider : FlutterPlugin, MethodChannel.MethodCallHandler {

    private lateinit var context: Context
    private lateinit var locationManager: LocationManager
    private lateinit var channel: MethodChannel

    private companion object {
        const val PROVIDER_NAME = "mapnolog_fuzzed"
        const val CHANNEL = "mapnolog/mocklocation"

        /** Минимальный интервал между подменами: дешевле батареи, незаметнее. */
        const val MIN_UPDATE_INTERVAL_MS = 500L
    }

    private var providerRegistered = false
    private var lastUpdateMs = 0L

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        context = flutterPluginBinding.applicationContext
        locationManager = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
        // Провайдер НЕ регистрируется на старте: без выбранного mock-app
        // addTestProvider падает с SecurityException и засоряет лог.
        // Регистрация происходит лениво при первой подмене.
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setMockLocation" -> {
                val lat = call.argument<Double>("latitude")
                val lon = call.argument<Double>("longitude")
                if (lat == null || lon == null ||
                    lat.isNaN() || lon.isNaN() ||
                    lat !in -90.0..90.0 || lon !in -180.0..180.0
                ) {
                    // Некорректные координаты не должны доходить до LocationManager.
                    result.success(false)
                    return
                }
                val speed = call.argument<Double>("speed")
                val heading = call.argument<Double>("heading")
                val accuracy = call.argument<Double>("accuracy")
                result.success(setMockLocation(lat, lon, speed, heading, accuracy))
            }
            "stopMockLocation" -> result.success(stopMockLocation())
            "isMockLocationEnabled" -> result.success(isMockLocationAvailable())
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        stopMockLocation()
    }

    private fun ensureProvider(): Boolean {
        if (providerRegistered) return true
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                registerProviderApi30()
            } else {
                registerProviderLegacy()
            }
            providerRegistered = true
            true
        } catch (e: SecurityException) {
            // Приложение не выбрано как mock provider — это нормальный
            // сценарий, UI покажет подсказку.
            providerRegistered = false
            false
        } catch (e: Exception) {
            providerRegistered = false
            false
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun registerProviderApi30() {
        try {
            locationManager.removeTestProvider(PROVIDER_NAME)
        } catch (_: Exception) {
            // Провайдера ещё нет — это ожидаемо.
        }
        locationManager.addTestProvider(
            PROVIDER_NAME,
            false, // requiresNetwork
            false, // requiresSatellite
            false, // requiresCell
            true,  // hasAltitude
            true,  // hasSpeed
            true,  // hasBearing
            true,  // hasVerticalAccuracy
            android.location.Criteria.POWER_LOW,
            android.location.Criteria.ACCURACY_FINE,
        )
        locationManager.setTestProviderEnabled(PROVIDER_NAME, true)
    }

    @Suppress("DEPRECATION")
    private fun registerProviderLegacy() {
        try {
            locationManager.removeTestProvider(PROVIDER_NAME)
        } catch (_: Exception) {
            // ignore
        }
        locationManager.addTestProvider(
            PROVIDER_NAME,
            false, false, false, true, true, true, true,
            android.location.Criteria.POWER_LOW,
            android.location.Criteria.ACCURACY_FINE,
        )
        locationManager.setTestProviderEnabled(PROVIDER_NAME, true)
    }

    private fun setMockLocation(
        latitude: Double,
        longitude: Double,
        speed: Double?,
        heading: Double?,
        accuracy: Double?,
    ): Boolean {
        if (!ensureProvider()) return false

        val now = SystemClock.elapsedRealtime()
        if (now - lastUpdateMs < MIN_UPDATE_INTERVAL_MS) {
            // Слишком частые апдейты не нужны и заметны как «дёрганый» трек.
            return true
        }
        lastUpdateMs = now

        // Точность приходит от fuzzer — реалистичный диапазон 8–25 м.
        val reportedAccuracy = (accuracy ?: 12.0).toFloat().coerceIn(3.0f, 60.0f)

        val location = Location(PROVIDER_NAME).apply {
            this.latitude = latitude
            this.longitude = longitude
            this.accuracy = reportedAccuracy
            this.time = System.currentTimeMillis()
            // Android отбрасывает фиксы без elapsedRealtimeNanos как «старые»:
            // без этой строки точка на карте может не обновиться вовсе.
            this.elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
            if (speed != null && speed.isFinite() && speed >= 0.0) {
                this.speed = speed.toFloat()
                this.speedAccuracyMetersPerSecond = 0.8f
            }
            if (heading != null && heading.isFinite()) {
                this.bearing = (heading.toFloat() % 360f + 360f) % 360f
                this.bearingAccuracyDegrees = 10f
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                this.verticalAccuracyMeters = 5f
            }
            // Маркер, по которому приложение может отличить свою же подмену.
            this.extras = Bundle().apply { putString("source", "mapnolog") }
        }

        return try {
            locationManager.setTestProviderLocation(PROVIDER_NAME, location)
            true
        } catch (e: SecurityException) {
            providerRegistered = false
            false
        } catch (e: Exception) {
            false
        }
    }

    private fun stopMockLocation(): Boolean {
        return try {
            if (providerRegistered) {
                locationManager.setTestProviderEnabled(PROVIDER_NAME, false)
                locationManager.removeTestProvider(PROVIDER_NAME)
            }
            providerRegistered = false
            lastUpdateMs = 0L
            true
        } catch (e: Exception) {
            providerRegistered = false
            false
        }
    }

    /**
     * Проверка «выбрано ли наше приложение как mock provider».
     *
     * MOCK_LOCATION_APP доступен только владельцу настройки на некоторых
     * прошивках, поэтому если прочитать его нельзя — считаем, что проверка
     * не удалась, и НЕ рапортуем true (best-effort).
     */
    private fun isMockLocationAvailable(): Boolean {
        return try {
            // Settings.Secure.MOCK_LOCATION_APP скрыт из SDK ( unsupported),
            // читаем по имени ключа — значение то же.
            val mockApp = Settings.Secure.getString(
                context.contentResolver,
                "mock_location_app",
            )
            if (mockApp != null) return mockApp == context.packageName

            // На API < 23 старое поведение: глобальный флаг разрешения.
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
                @Suppress("DEPRECATION")
                return Settings.Secure.getInt(
                    context.contentResolver,
                    Settings.Secure.ALLOW_MOCK_LOCATION,
                    0,
                ) == 1
            }
            false
        } catch (_: Exception) {
            false
        }
    }
}