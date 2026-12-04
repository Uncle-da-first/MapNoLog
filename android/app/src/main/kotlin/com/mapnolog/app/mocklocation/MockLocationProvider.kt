package com.mapnolog.app.mocklocation

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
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
 *   • android.permission.ACCESS_MOCK_LOCATION
 *   • На устройстве включена опция "Mock locations" (режим разработчика)
 *   • Приложение установлено как выбранный источник mock location
 *     (Настройки → Разработчики → Приложение для фиктивного определения места)
 */
class MockLocationProvider : FlutterPlugin, MethodChannel.MethodCallHandler {

    private lateinit var context: Context
    private lateinit var locationManager: LocationManager
    private lateinit var channel: MethodChannel

    private const val PROVIDER_NAME = "mapnolog_fuzzed"
    private const val CHANNEL = "mapnolog/mocklocation"

    private var providerRegistered = false

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        context = flutterPluginBinding.applicationContext
        locationManager = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)

        // Регистрируем тестовый провайдер один раз при старте
        registerProviderOnce()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setMockLocation" -> {
                val lat = call.argument<Double>("latitude") ?: 0.0
                val lon = call.argument<Double>("longitude") ?: 0.0
                result.success(setMockLocation(lat, lon))
            }
            "stopMockLocation" -> {
                result.success(stopMockLocation())
            }
            "isMockLocationEnabled" -> {
                result.success(isMockLocationAvailable())
            }
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        stopMockLocation()
    }

    /// Регистрируем test provider один раз. На API 30+ тоже нужен addTestProvider,
    /// иначе setTestProviderLocation вернёт false / выбросит исключение.
    private fun registerProviderOnce() {
        if (providerRegistered) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                registerProviderApi30()
            } else {
                registerProviderLegacy()
            }
            providerRegistered = true
        } catch (e: Exception) {
            providerRegistered = false
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun registerProviderApi30() {
        // На Android 11+ addTestProvider всё ещё работает для приложений с ACCESS_MOCK_LOCATION
        locationManager.addTestProvider(
            PROVIDER_NAME,
            false, // requiresNetwork
            false, // requiresSatellite
            true,  // requiresCell
            true,  // hasAltitude
            true,  // hasSpeed
            true,  // hasBearing
            true,  // hasVerticalAccuracy
            android.location.Criteria.POWER_LOW,
            android.location.Criteria.ACCURACY_FINE
        )
        locationManager.setTestProviderEnabled(PROVIDER_NAME, true)
        locationManager.setTestProviderStatus(
            PROVIDER_NAME,
            LocationManager.AVAILABLE,
            null,
            System.currentTimeMillis()
        )
    }

    @Suppress("DEPRECATION")
    private fun registerProviderLegacy() {
        locationManager.addTestProvider(
            PROVIDER_NAME,
            false, false, true, true, true, true, true,
            android.location.Criteria.POWER_LOW,
            android.location.Criteria.ACCURACY_FINE
        )
        locationManager.setTestProviderEnabled(PROVIDER_NAME, true)
    }

    private fun setMockLocation(latitude: Double, longitude: Double): Boolean {
        if (!providerRegistered) {
            registerProviderOnce()
            if (!providerRegistered) return false
        }

        // Реалистичная точность 12–25 м + небольшой шум, чтобы не выглядеть как симулятор
        val accuracy = 12.0f + (Math.random() * 13.0f).toFloat()

        val location = Location(PROVIDER_NAME).apply {
            this.latitude = latitude
            this.longitude = longitude
            this.accuracy = accuracy
            this.time = System.currentTimeMillis()
            this.extras = Bundle().apply { putString("source", "mapnolog") }
        }

        return try {
            locationManager.setTestProviderLocation(PROVIDER_NAME, location)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun stopMockLocation(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                locationManager.setTestProviderEnabled(PROVIDER_NAME, false)
                locationManager.removeTestProvider(PROVIDER_NAME)
            } else {
                locationManager.setTestProviderEnabled(PROVIDER_NAME, false)
                locationManager.removeTestProvider(PROVIDER_NAME)
            }
            providerRegistered = false
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun isMockLocationAvailable(): Boolean {
        return try {
            // Android 6+: главный критерий — выбран ли наш package как mock location app
            val mockApp = Settings.Secure.getString(
                context.contentResolver,
                "mock_location_app" // Settings.Secure.MOCK_LOCATION_APP (устарел с API 23, но константа ещё нужна)
            )

            if (mockApp != null && mockApp == context.packageName) {
                return true
            }

            // Fallback для очень старых устройств (API < 23)
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
                @Suppress("DEPRECATION")
                val legacy = Settings.Secure.getInt(
                    context.contentResolver,
                    Settings.Secure.ALLOW_MOCK_LOCATION,
                    0
                ) == 1
                return legacy
            }

            // На современных Android, если MOCK_LOCATION_APP не наш — mock недоступен
            false
        } catch (_: Exception) {
            false
        }
    }
}
