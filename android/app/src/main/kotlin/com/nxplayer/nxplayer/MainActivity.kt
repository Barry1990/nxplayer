package com.nxplayer.nxplayer

import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private val brightnessChannel = "com.nxplayer.nxplayer/screen_brightness"
    private val deviceInfoChannel = "com.nxplayer.nxplayer/device_info"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, deviceInfoChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isTv" -> {
                        val uiModeManager =
                            getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
                        val isTvMode =
                            uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
                        val hasLeanback =
                            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
                        result.success(isTvMode || hasLeanback)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, brightnessChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "get" -> {
                        val value = window.attributes.screenBrightness
                        if (value < 0f) {
                            result.success(null)
                        } else {
                            result.success(value.toDouble().coerceIn(0.0, 1.0))
                        }
                    }
                    "set" -> {
                        val brightness = (call.argument<Number>("value")?.toFloat() ?: 0.5f)
                            .coerceIn(0.01f, 1.0f)
                        val attrs = window.attributes
                        attrs.screenBrightness = brightness
                        window.attributes = attrs
                        result.success(null)
                    }
                    "reset" -> {
                        val attrs = window.attributes
                        attrs.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        window.attributes = attrs
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
