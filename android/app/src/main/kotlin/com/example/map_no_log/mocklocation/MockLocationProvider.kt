package com.example.map_no_log.mocklocation

import android.content.Context
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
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
 */
class MockLocationProvider : FlutterPlugin, MethodChannel.MethodCallHandler {

    private lateinit var context: Context
    private lateinit var locationManager: LocationManager
    private lateinit var channel: MethodChannel

    private const val PROVIDER_NAME = "mapnolog_fuzzed"
    private const val CHANNEL = "mapnolog/mocklocation"

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        context = flutterPluginBinding.applicationContext
        locationManager = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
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
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        stopMockLocation()
    }

    private fun setMockLocation(latitude: Double, longitude: Double): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                setMockLocationApi30(latitude, longitude)
            } else {
                setMockLocationLegacy(latitude, longitude)
            }
        } catch (e: Exception) {
            false
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun setMockLocationApi30(latitude: Double, longitude: Double): Boolean {
        val location = Location(PROVIDER_NAME).apply {
            this.latitude = latitude
            this.longitude = longitude
            this.accuracy = 5.0f
            this.time = System.currentTimeMillis()
            this.extras = Bundle().apply { putString("source", "mapnolog") }
        }
        locationManager.setTestProviderLocation(PROVIDER_NAME, location)
        true
    }

    @Suppress("DEPRECATION")
    private fun setMockLocationLegacy(latitude: Double, longitude: Double): Boolean {
        try {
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

            val location = Location(PROVIDER_NAME).apply {
                this.latitude = latitude
                this.longitude = longitude
                this.accuracy = 5.0f
                this.time = System.currentTimeMillis()
            }
            locationManager.setTestProviderLocation(PROVIDER_NAME, location)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun stopMockLocation(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                // На API 30+ нет прямого disable, просто перестаём слать локации
                true
            } else {
                locationManager.setTestProviderEnabled(PROVIDER_NAME, false)
                locationManager.removeTestProvider(PROVIDER_NAME)
                true
            }
        } catch (e: Exception) {
            false
        }
    }
}
